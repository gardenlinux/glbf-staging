# Backporting an nginx security fix

1. Check the Debian Security Tracker and upstream release history for all commits that fix the CVE in the chosen upstream release. If needed, fetch its tag with `git fetch https://github.com/nginx/nginx.git tag release-X.Y.Z`. Export each commit with `git format-patch -1 --stdout COMMIT > /tmp/CVE-YYYY-NNNN.patch`.

   If a CVE requires multiple patches, number them in application order with a dot before the number (`CVE-YYYY-NNNN.1.patch`, `CVE-YYYY-NNNN.2.patch`, and so on).

2. Add `Origin: upstream, UPSTREAM_COMMIT_URL` at the top of the patch.
3. In a clean checkout of the target Debian branch, apply the existing series and import the patch. Quilt adds it to `debian/patches/series`.

   ```sh
   export QUILT_PATCHES=debian/patches
   quilt push -a &&
   quilt import /tmp/CVE-YYYY-NNNN.patch &&
   quilt push --fuzz=0 &&
   quilt refresh -p ab --no-index --no-timestamps &&
   quilt pop -a
   ```

4. Add an entry to `debian/changelog` that explicitly names the CVE (`CVE-YYYY-NNNN`).

## Preserving the ABI

Backports must preserve the nginx module ABI, especially in Debian stable and oldstable. If the upstream patch changes the layout of a public struct or otherwise breaks the ABI, adapt it as follows.

1. Add a `Debian backport note:` before the `---` separator. Briefly explain how the backport differs from upstream and how it preserves the ABI.
2. Put new internal declarations in a **private `.hh` header** alongside the public `.h` header. Include the `.hh` directly from the `.c` files that need it. Preserve the public header as-is. The `nginx-dev` build copies only `*.h` headers from `src/`. [debian/rules](../rules)
3. The ABI autopkgtest compares public `nginx-dev` headers with those from available versions that declare the same ABI. It reports any differences and fails the test. [debian/tests/abicheck](../tests/abicheck)
