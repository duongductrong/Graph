#!/usr/bin/env python3
"""Reproduce Graph's native grammar packages from checksum-pinned upstream archives.

Run from any directory. --record-checksums is only needed when deliberately adding
or updating a pin in grammars.json. No downloads or code generation happen at build
time. Keep upstream parser/scanner sources and query files unmodified.
"""

import argparse
import concurrent.futures
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import subprocess
import tarfile
import tempfile
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
CATALOG = Path(__file__).with_name("grammars.json")


def write(path, data):
    """Avoid rebuilding every native parser when reproducing unchanged pins."""
    if isinstance(data, str):
        data = data.encode("utf-8")
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists() or path.read_bytes() != data:
        path.write_bytes(data)


def vendor(pin, record_checksums):
    url = f"https://codeload.github.com/{pin['repository']}/tar.gz/{pin['ref']}"
    cache = Path(tempfile.gettempdir()) / ("graph-grammar-" + hashlib.sha256(url.encode()).hexdigest() + ".tar.gz")
    if cache.exists():
        archive = cache.read_bytes()
    else:
        with urllib.request.urlopen(url, timeout=120) as response:
            archive = response.read()
        cache.write_bytes(archive)
    checksum = hashlib.sha256(archive).hexdigest()
    if not record_checksums and pin.get("sha256") != checksum:
        raise ValueError(f"Archive checksum mismatch: {pin['repository']}")
    pin["sha256"] = checksum
    destination = ROOT / "Vendor" / pin["module"]
    sources = []
    resources = set()
    license_text = None
    with tempfile.TemporaryDirectory(prefix="graph-grammar-") as generated, tarfile.open(fileobj=io.BytesIO(archive), mode="r:gz") as tar:
        if "generate" in pin:
            previous = destination / "UPSTREAM.json"
            parser_file = destination / "src/parser.c"
            can_reuse = previous.exists() and parser_file.exists() and json.loads(previous.read_text()).get("ref") == pin["ref"]
            generated_checksum = hashlib.sha256(parser_file.read_bytes()).hexdigest() if can_reuse else None
            can_reuse = can_reuse and (record_checksums or generated_checksum == pin.get("generated_sha256"))
            for member in tar.getmembers():
                path = PurePosixPath(*PurePosixPath(member.name).parts[1:])
                if not member.isfile() or not path.parts or ".." in path.parts:
                    continue
                if str(path) in ("grammar.js", "tree-sitter.json") or str(path).startswith("grammar/"):
                    target = Path(generated) / str(path)
                    target.parent.mkdir(parents=True, exist_ok=True)
                    target.write_bytes(tar.extractfile(member).read())
            if can_reuse:
                sources.append("src/parser.c")
            else:
                subprocess.run(["npx", "--yes", "--package=tree-sitter-cli@" + pin["generate"], "--", "tree-sitter", "generate", "--abi", "15"], cwd=generated, check=True)
                for source in (Path(generated) / "src").rglob("*"):
                    if source.is_file() and source.suffix in (".c", ".h"):
                        relative = source.relative_to(generated)
                        target = destination / relative
                        target.parent.mkdir(parents=True, exist_ok=True)
                        write(target, source.read_bytes())
                        if source.name == "parser.c":
                            sources.append(str(relative))
                generated_checksum = hashlib.sha256(parser_file.read_bytes()).hexdigest()
                if not record_checksums and generated_checksum != pin.get("generated_sha256"):
                    raise ValueError("Generated parser checksum mismatch")
            pin["generated_sha256"] = generated_checksum
        for member in tar.getmembers():
            if not member.isfile():
                continue
            path = PurePosixPath(*PurePosixPath(member.name).parts[1:])
            if not path.parts or ".." in path.parts:
                continue
            name = str(path)
            data = None
            if name == pin.get("license_file", "LICENSE"):
                data = tar.extractfile(member).read()
                license_text = data.decode("utf-8")
                path = PurePosixPath("LICENSE")
            elif name in pin.get("extra_files", []):
                data = tar.extractfile(member).read()
            elif any(name.startswith(prefix + "/") for prefix in pin["source_roots"]):
                if path.suffix in (".c", ".cc", ".h"):
                    data = tar.extractfile(member).read()
                    if path.name in ("parser.c", "scanner.c", "scanner.cc"):
                        sources.append(name)
            elif any(name.startswith(prefix + "/") for prefix in pin["query_roots"]):
                if path.suffix == ".scm":
                    data = tar.extractfile(member).read()
                    prefix = next(p for p in pin["query_roots"] if name.startswith(p + "/"))
                    suffix = pin["query_roots"][prefix]
                    path = PurePosixPath("queries") / suffix / name[len(prefix) + 1:]
                    resources.add("queries")
            if data is not None:
                target = destination / str(path)
                target.parent.mkdir(parents=True, exist_ok=True)
                write(target, data)
    for target, original in pin.get("query_overrides", {}).items():
        path = destination / "queries" / target
        path.parent.mkdir(parents=True, exist_ok=True)
        write(path, (CATALOG.parent / original).read_bytes())
        resources.add("queries")
    if not license_text or not sources or not resources:
        raise ValueError(f"Missing license, generated sources, or queries: {pin['repository']}")
    for target, original in pin.get("additional_licenses", {}).items():
        text = (CATALOG.parent / original).read_text()
        write(destination / target, text)
        license_text = license_text.rstrip() + "\n\n" + text
    if pin.get("disable_debug_logging"):
        sources.remove("src/scanner.c")
        sources.append("src/scanner-wrapper.c")
        write(destination / "src/scanner-wrapper.c", '// Keep upstream scanner logging off even when Xcode defines DEBUG.\n#undef DEBUG\n#include "scanner.c"\n')
    module = pin["module"]
    headers = destination / "bindings/swift"
    headers.mkdir(parents=True, exist_ok=True)
    declarations = "\n".join(f"const TSLanguage *{symbol}(void);" for symbol in pin["symbols"])
    write(headers / f"{module}.h",
        "#pragma once\n#ifdef __cplusplus\nextern \"C\" {\n#endif\n"
        f"typedef struct TSLanguage TSLanguage;\n{declarations}\n"
        "#ifdef __cplusplus\n}\n#endif\n"
    )
    source_list = ", ".join(json.dumps(s) for s in sorted(sources))
    search_paths = ", ".join(f'.headerSearchPath("{s}")' for s in pin["source_roots"])
    write(destination / "Package.swift", f'''// swift-tools-version:5.3
// Vendored from https://github.com/{pin["repository"]} ({pin["ref"]}, {pin["license"]}).
// Generated by scripts/syntax/vendor_grammars.py. See UPSTREAM.json for the archive checksum.
import PackageDescription

let package = Package(
    name: "{module}",
    products: [.library(name: "{module}", targets: ["{module}"])],
    targets: [
        .target(name: "{module}", path: ".",
                sources: [{source_list}],
                resources: [.copy("queries")],
                publicHeadersPath: "bindings/swift",
                cSettings: [{search_paths}])
    ],
    cLanguageStandard: .c11
)
''')
    write(destination / "UPSTREAM.json", json.dumps(pin, indent=2) + "\n")
    return pin, license_text


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--record-checksums", action="store_true")
    args = parser.parse_args()
    pins = json.loads(CATALOG.read_text())
    with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
        results = list(pool.map(lambda p: vendor(p, args.record_checksums), pins))
    if args.record_checksums:
        write(CATALOG, json.dumps([p for p, _ in results], indent=2) + "\n")
    swift = ["// Generated by scripts/syntax/vendor_grammars.py; licenses are verbatim from upstream.",
             "import Foundation", "", "extension ThirdPartyComponent {", "    static let bundledGrammars: [ThirdPartyComponent] = ["]
    notices = ["# Bundled Tree-sitter grammars", "", "Generated from `scripts/syntax/grammars.json`. Source, version, and archive checksums are recorded in each package's `UPSTREAM.json`.", ""]
    for pin, license_text in results:
        swift += [f'        ThirdPartyComponent(name: "{pin["name"]}", version: "{pin["version"]}", license: "{pin["license"]}",',
                  f'                            summary: "{pin["title"]} grammar.", purpose: .syntaxHighlighting,',
                  f'                            url: URL(string: "https://github.com/{pin["repository"]}")!,',
                  '                            licenseText: #"""', license_text.rstrip(), '"""#),']
        notices += [f'## {pin["name"]} {pin["version"]}', "", f'Source: https://github.com/{pin["repository"]}/tree/{pin["ref"]}', "", license_text.rstrip(), ""]
    swift += ["    ]", "}", ""]
    write(ROOT / "Graph/Core/Licenses/BundledGrammarLicenses.swift", "\n".join(swift))
    write(ROOT / "docs/GRAMMAR_LICENSES.md", "\n".join(notices))
    print(f"Vendored {len(results)} checksum-pinned grammar packages.")


if __name__ == "__main__":
    main()
