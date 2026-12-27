# Pinned upstream and build constants — single source of truth for the
# fetch/build/smoke scripts. Pinned by SIL-1399 (Stage 1).

UPSTREAM_REPO="QuantumNous/new-api"
UPSTREAM_TAG="v1.0.0-rc.53"
UPSTREAM_COMMIT="0143253591179419b6a1a374ee8e350018dd6c66"
TARBALL_URL="https://github.com/${UPSTREAM_REPO}/archive/refs/tags/${UPSTREAM_TAG}.tar.gz"
TARBALL_SHA256="313db893ea5a43d42d155f765c466ac3b66a5d2e503fe550b1fbb67cae64304b"

# Committer date of UPSTREAM_COMMIT (2026-12-17T15:34:04Z). Fixed so that any
# downstream archiving (Stage 2 ipk) is reproducible.
SOURCE_DATE_EPOCH="1797521644"

# Version string baked into the binary via -X common.Version and passed to the
# frontend as VITE_REACT_APP_VERSION. The in-tree VERSION file is empty at
# this tag, so we use the tag itself — same value upstream release.yml uses
# (VERSION=${GITHUB_REF#refs/tags/}).
NEW_API_VERSION="${UPSTREAM_TAG}"

# Go module path used for the -X ldflags flag.
GO_MODULE="github.com/QuantumNous/new-api"