# legacy-builder — Garden Linux features built by glbx

This directory drives glbx's legacy-builder compat mode: Garden Linux
images built from (lightly adapted) Garden Linux features, with every
package coming from this repo's graph. glbx reimplements the builder's
engine (feature resolution, configure stages, image plan, default disk
image); the features are the interface. See the glbx documentation
(`doc/src/concepts/legacy-builder.md`, `doc/src/impl/legacy-builder.md`).

| path | what |
|---|---|
| `UPSTREAM` | gardenlinux commit `features/` and `requirements.defs` were mirrored from |
| `features/` | mirror of gardenlinux `features/`; local changes are separate commits on top |
| `requirements.defs` | mirror of gardenlinux `requirements.defs` |
| `config.yml` | bootstrap set, Garden Linux name → local binary map (alias/skip), signing keys, `tempfs_size` |
| `flavors.yml` | the default `glbx build` set (`<cname>-<arch>`) |
| `cert/` | dev certificates, secure-boot `.auth`/`.der` files and `GUID.txt`, staged as `/builder/cert`; its `*.key` files are never staged |
| `helpers/` | `uuid_hash`, `makedisk`, staged as `/builder/image.d` |
| `tooling/configure/` | Debian tooling present while the rootfs is configured (rootfs Layer 1) |
| `tooling/image/` | the image-phase assembly container |

## Building

```
glbx build --target legacy-builder-disk:kvm-gardener_prod:amd64
glbx build --target legacy-builder-rootfs:aws-gardener_prod:amd64
glbx legacy resolve kvm-gardener_prod      # features, packages, image plan, staged files
```

Any cname the builder accepts is a valid target; a cname with a platform
count other than one needs `GLBX_LEGACY_ALLOW_FRANKENSTEIN=1`.

## Re-syncing the mirror

```
old=$(cat legacy-builder/UPSTREAM); new=<gardenlinux commit>
git -C ../gardenlinux diff --binary "$old" "$new" -- features requirements.defs \
  | git apply --directory=legacy-builder -3
echo "$(git -C ../gardenlinux rev-parse "$new")" > legacy-builder/UPSTREAM
```

Resolve conflicts against the local feature commits, then regenerate the
tooling locks if needed:

```
glbx lockfile legacy-builder:configure
glbx lockfile legacy-builder:image
```

## Dev keys

`cert/` was generated once with gardenlinux's `cert/` tooling (`make
oci-sign.crt secureboot.{pk,null.pk,kek,db}.auth secureboot.{pk,kek,db}.der`
in a copy of `gardenlinux/cert`, no KMS) and committed, so the `.auth`
timestamps are frozen. Every key the tooling generates is the repo's test RSA
key: each `cert/*.key` is a symlink to `../../keys/priv_rsa-2048.key`.
They are development keys only.
