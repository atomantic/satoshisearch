# Container image vulnerability evidence

The **Container image evidence** workflow runs on pull requests, pushes to
`main`, and Mondays at 05:23 UTC. A pull request can change any file copied by
the Dockerfile, so the workflow runs without a path filter. It builds and scans
`grind-build`, `build`, and the final image on Linux amd64, and pulls the image
declared by Umbrel's `web` service for Linux amd64 and arm64. The workflow uses
GitHub-hosted runners with read-only repository access, anonymous registry
pulls, and no package publication.

Open the Actions run and download the `image-evidence-*` artifact for the
target, architecture, and attempt you want to audit. Each artifact contains
`provenance.json`. A target with `status: complete` also contains Trivy's
`findings.json` and a CycloneDX SBOM in `sbom.cdx.json`. The same image scan
produces both reports. An `unavailable` record names the failed phase and its
exit code. Check the corresponding job log for details. A failed target makes
its own job red and the other jobs continue. A missing artifact means there
is no coverage for that target, including when runner setup or upload failed.

To check coverage for an audit:

1. Match the platform and the image config digest, which binds the image
   configuration and its layer contents. Also match the manifest or index digest
   when present. The classic Docker exporter can supply only the config digest
   for local builds. Umbrel always records both the registry pull digest and the
   platform-specific config digest. Resolve the deployment tag again because
   tags can move.
2. Match the SHA-256 hashes of the Dockerfile and Compose recipe. The commit
   identifies the source tree, and the npm manifest and lockfile are hashed
   separately. Use a default-branch run for default-branch evidence.
3. Require both reports and `status: complete`. Compare the run time and the
   scanner's `VulnerabilityDB.UpdatedAt` against the audit date. Reject evidence
   if either is more than 14 days old. `DownloadedAt` records when the database
   was retrieved. The report's creation timestamp records the scan time.

Review findings by target, installed version, fixed version, and vendor
advisory. Trivy JSON includes all severities, including unknown, with
`PrimaryURL` and `References` where the upstream database supplies them. Check
Debian packages in the [Debian Security Tracker](https://security-tracker.debian.org/tracker/),
npm packages in the [GitHub Advisory Database](https://github.com/advisories),
and Node itself against [Node.js security releases](https://nodejs.org/en/blog/vulnerability).
Track fixes with the target digest and upstream advisory and confirm them on a
new scan. Findings alone leave the evidence job successful. Trivy inventories
packages it can identify. A statically linked or otherwise unrecognized native
component still needs source-level provenance and separate advisory review.

If the Umbrel registry denies access, maintainers must restore authorized
read access to the image in the recipe. An app image built from this checkout
cannot establish coverage for that deployed digest. For a local reproduction
from a clean checkout, use Docker with Buildx and Compose, Bash, jq, and the
workflow's pinned Trivy release for your host:

```sh
evidence_dir=$(mktemp -d)
bash scripts/scan-image.sh final linux/amd64 "$evidence_dir/final" /absolute/path/to/trivy
bash scripts/scan-image.sh umbrel-web linux/amd64 "$evidence_dir/umbrel" /absolute/path/to/trivy
```
