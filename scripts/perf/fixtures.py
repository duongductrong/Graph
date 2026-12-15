"""Build throwaway local repos. Never run Git writes against a source repository."""
from pathlib import Path
import os, subprocess, sys

data = Path(sys.argv[1]).resolve()
data.mkdir(exist_ok=True)
env = {k:v for k,v in os.environ.items() if not k.startswith("GIT_")}
env.update(GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1", GIT_TERMINAL_PROMPT="0",
           GIT_COMMITTER_NAME="Bench", GIT_COMMITTER_EMAIL="bench@example.invalid")

def git(repo, *args, stdin=None):
    return subprocess.run(["/usr/bin/git", *args], cwd=repo, env=env, input=stdin, check=True,
                          stdout=subprocess.PIPE).stdout.decode().strip()

def new(name, head="main"):
    repo = data / name
    repo.mkdir()
    git(repo, "init", "-q", "-b", head)
    git(repo, "config", "gc.auto", "0")
    return repo

def history(repo, count, files):
    # Eight trunk commits, one side commit based on an earlier trunk point, one merge.
    p = subprocess.Popen(["/usr/bin/git", "fast-import", "--quiet"], cwd=repo, env=env, stdin=subprocess.PIPE)
    def emit(s):
        p.stdin.write(s.encode())
    emit("blob\nmark :1\ndata 5\nseed\n\n")
    for i in range(1, count+1):
        side = i % 10 == 9
        ref = "refs/heads/side" if side else "refs/heads/main"
        subject = f"Update package {i % 100} build {i}"
        emit(f"commit {ref}\nmark :{i+1}\ncommitter Dev {i%31} <dev{i%31}@example.invalid> {1650000000+i*30} +0000\ndata {len(subject)}\n{subject}\n")
        if side:
            emit(f"from :{i-4}\n")
        if i % 10 == 0:
            emit(f"merge :{i}\n")
        if i == 1:
            for j in range(files-1):
                emit(f"M 100644 :1 packages/pkg{j%100:02}/src/File{j:06}.ts\n")
        value = str(i)
        emit(f"M 100644 inline VERSION\ndata {len(value)}\n{value}\n\n")
    emit("reset refs/heads/side\n\ndone\n")
    p.stdin.close()
    if p.wait():
        raise RuntimeError("fast-import failed")
    assert int(git(repo,"rev-list","--count","HEAD")) == count
    git(repo,"read-tree","--reset","-u","HEAD")
    assert len(git(repo,"ls-files").splitlines()) == files

def populate(label, commits, files, local, remote, tags, links, dirty):
    r = new(label)
    print(label, "importing", flush=True)
    history(r, commits, files)
    shas = git(r, "rev-list", "--topo-order", "HEAD").splitlines()
    git(r, "remote", "add", "origin", "../offline.git")
    def branch(i):
        return f"team-{i%40:02}/feature-{i:05}"
    commands = []
    for i in range(1, local):
        commands.append(f"create refs/heads/{branch(i)} {shas[(i*41)%commits]}")
    for i in range(1, remote+1):
        commands.append(f"create refs/remotes/origin/{branch(i)} {shas[(i*41+20)%commits]}")
    for i in range(tags):
        commands.append(f"create refs/tags/v1.{i//100}.{i%100} {shas[i*commits//tags]}")
    git(r,"update-ref","--stdin",stdin=("\n".join(commands)+"\n").encode())
    with (r/".git/config").open("a") as f:
        for i in range(1, 1+local//10):
            f.write(f'[branch "{branch(i)}"]\n\tremote = origin\n\tmerge = refs/heads/{branch(i)}\n')
    git(r, "pack-refs", "--all")
    git(r, "commit-graph", "write", "--reachable")
    print(label, "adding linked worktrees", flush=True)
    for i in range(1, links+1):
        w = data / f"{label}-review-{i:03}"
        if i == 1:
            git(r, "worktree", "add", "-q", str(w), branch(i))
        else:
            git(r, "worktree", "add", "-q", "--no-checkout", str(w), branch(i))
            git(w, "sparse-checkout", "set", "--cone", "--sparse-index", f"packages/pkg{i%100:02}")
            git(w, "read-tree", "-mu", "HEAD")
        if i % 2:
            (w/"untracked.txt").write_text("changed\n")
        assert bool(git(w,"status","--porcelain")) == bool(i % 2)
    for j in range(dirty):
        if j % 2:
            (r/f"generated-{j:06}.txt").write_text("new\n")
        else:
            (r/f"packages/pkg{j%100:02}/src/File{j:06}.ts").write_text("edited\n")
    assert len(git(r,"status","--porcelain","--untracked-files=all").splitlines()) == dirty
    assert len(git(r,"worktree","list","--porcelain").split("worktree ")) == links+2
    print(label, "OK", flush=True)

if len(sys.argv) > 2:
    source = Path(sys.argv[2]).resolve()
    control = new("control", git(source,"symbolic-ref","--short","HEAD"))
    git(control,"fetch","-q","--no-recurse-submodules","--no-tags", "--update-head-ok", str(source),
        *[f"+refs/{ns}/*:refs/{ns}/*" for ns in ("heads","tags","remotes")])
    git(control,"read-tree","--reset","-u","HEAD")
    print("control", git(control,"rev-parse","--short","HEAD"), flush=True)

populate("small", 3000, 2000, 20, 80, 20, 2, 20)
populate("large", 100000, 100000, 1000, 9000, 2000, 10, 5000)
populate("stress", 100000, 100000, 5000, 45000, 10000, 100, 5000)
