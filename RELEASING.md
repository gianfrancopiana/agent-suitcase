# Releases

A push to `main` that changes the app makes a new release. GitHub runs the tests, builds the app for Apple silicon and Intel, signs it, and sends it to Apple for notarization. Then it publishes `Agent-Suitcase.dmg` and `appcast.xml`. The version is `0.1.` and the number of the run.

A push that changes only the site, the license, or a `.md` file in the root does not make a release.

An installed release reads `appcast.xml` from the newest release once a day, and offers the new version. It checks the signature of your update key. [Sparkle](https://sparkle-project.org) does this work. It needs a public repo.

If you lose the update key, make a new one with step 5. Installed releases accept the new key if the disk image is notarized and has a Developer ID signature of the same team. Do not change the certificate and the update key in the same release.

## Set it up one time

You need a paid membership of the Apple Developer Program. Use the team that you want visitors to see as the developer. You must be the Account Holder of that team, because only this role can create the certificate.

1. In Xcode, open Settings > Accounts and select the team. Select Manage Certificates, then add a "Developer ID Application" certificate.
2. In Keychain Access, export that certificate with its private key as `certificate.p12`. Choose a password.
3. In App Store Connect, open Users and Access > Integrations. If App Store Connect asks for it, request access to the API first. Create a team key with the Developer role, and download the `.p8` file.
4. Add these secrets to the repo:

```bash
base64 -i certificate.p12 | gh secret set DEVELOPER_ID_CERTIFICATE
gh secret set DEVELOPER_ID_PASSWORD
gh secret set NOTARY_KEY < AuthKey_XXXXXXXXXX.p8
gh secret set NOTARY_KEY_ID
gh secret set NOTARY_ISSUER
```

5. Make the update key. The second command makes it in your Keychain and shows the public part. Put that part in `update_key` in `Scripts/build-app.sh`.

```bash
swift build
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account agentsuitcase
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account agentsuitcase -x ~/update.key
gh secret set UPDATE_KEY < ~/update.key
```

6. Keep the three files in a safe place outside the repo.
7. If you changed `update_key`, commit and push it. The push starts a run. If you changed only secrets, open Actions on GitHub, select the newest run, and select "Re-run all jobs".

Without `DEVELOPER_ID_CERTIFICATE`, a run tests and builds the app, but it does not publish.

## Build a disk image on your Mac

```bash
Scripts/build-dmg.sh
```

The image is at `build/Agent-Suitcase.dmg`. It is not notarized, so use it only for tests.
