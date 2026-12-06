# Release signing and verification

Without signing, `install.exe` downloads the current branch ZIP and runs whatever it
contains. Anyone who can push to `main` can therefore change what users install. This
repository supports two independent protections. Both are **off until you configure
them** and nothing breaks while they are off.

## 1. Signed release manifest (code integrity)

How it works:

1. CI builds `release/manifest.json`: the SHA-256 of every executable file under `Src/`
   plus the commit they belong to, signed with an RSA key.
2. `install.exe` carries the matching public key (`$releasePublicKeyXml` in
   `Src/install.ps1`). It verifies the signature, downloads **that exact commit**
   (not the moving branch), and checks every hash — and that no unlisted executable
   exists under `Src/` — before it touches the existing installation.

One-time setup:

```bash
scripts/generate_signing_key.sh release-signing-key.pem   # prints the public key XML
```

1. Add the contents of `release-signing-key.pem` as the repository secret
   `RELEASE_SIGNING_KEY`, then delete the file.
2. Paste the printed XML into `$releasePublicKeyXml` in `Src/install.ps1` and merge.
3. After the next build, `release/manifest.json` appears and installers verify against it.

Once the key is set, installation **fails closed** if the manifest is missing, invalid,
or does not match the downloaded files.

## 2. Authenticode signature on the EXE files

Add the secrets `CODESIGN_PFX_BASE64` (base64 of your code-signing `.pfx`) and
`CODESIGN_PFX_PASSWORD`. The `sign` job then signs and verifies both executables with
`signtool` and a DigiCert timestamp. Without the secrets the binaries stay unsigned.

## Make the secrets meaningful

These protections only help if an attacker with write access cannot simply have CI sign
their code. In the repository settings:

- protect `main` (require pull requests / reviews, disallow direct pushes);
- store the secrets in an Environment that requires approval, and restrict it to `main`;
- restrict who can edit `.github/workflows/`.

## Limits

- A signed older manifest could be replayed (rollback). Rotate the key if a vulnerable
  release was ever signed.
- Daily updates of `Src/config.json` and images are not covered by the manifest; they are
  validated by the client (`Test-JsonConfigFile`, image checks) instead.
