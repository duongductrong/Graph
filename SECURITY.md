# Security policy

## Supported versions

Security fixes are shipped for the [latest stable release](https://github.com/duongductrong/Graph/releases/latest). Update to the current stable version if you are on an older release. Reports affecting current development builds are welcome. Include the commit SHA if you built from source.

## Report a vulnerability privately

Use GitHub's **Report a vulnerability** form to share the details with the maintainer. Keep the report and any related fixes private while disclosure is coordinated. [Open a private vulnerability report](https://github.com/duongductrong/Graph/security/advisories/new).

If GitHub's reporting form is unavailable, use the email listed on the [maintainer's contact page](https://trongduong.com/).

Include what you know about the following.

- Affected Graph version and build or commit SHA, macOS version, and Git version when relevant.
- The affected component, any required setup, and enough detail to reproduce the issue with a disposable repository or synthetic data.
- The observed impact and what access or user interaction is required.
- Relevant screenshots or logs with credentials and private repository details removed.

The maintainer will use the private report for follow-up and coordinate publication of any fix, mitigation, and advisory with the reporter. Published advisories appear on the [GitHub Security Advisories page](https://github.com/duongductrong/Graph/security/advisories).

## How Graph runs

- **App privileges.** Graph runs with the signed-in user's permissions outside the macOS App Sandbox. Distributed builds use Hardened Runtime, Developer ID signing, and Apple notarization. Get official builds from [GitHub Releases](https://github.com/duongductrong/Graph/releases). In-app updates use Sparkle and signed update packages.
- **Git and credentials.** Graph runs Git locally. Git uses your configured hooks, SSH agent, credential helpers, and remote authentication. Graph's `graph-askpass` helper displays credential prompts, and saved HTTPS tokens go through Git's credential helper. Remote Git activity includes background fetches when enabled.
- **AI commit messages.** If you request an AI-generated commit message, Graph passes the staged diff to the CLI or custom command you configured. That command and its provider determine how the diff is processed or transmitted.

For implementation and release details, see the [architecture guide](docs/ARCHITECTURE.md) and the [release guide](docs/RELEASE_GUIDE.md).
