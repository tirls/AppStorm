# Local installation certificates

iOS installs an app from an `itms-services://` manifest only over HTTPS with a
trusted certificate. App Storm's install server (`AppStorm/Backend/Installer/`) runs on
the device and answers `https://localhost.tirls.cn:<port>`; the public DNS
record of `localhost.tirls.cn` is `127.0.0.1`, so the name always reaches the
device itself.

## A CA per device

Since 4.3 no certificate or key ships in the repository or the app. The first
time the installer needs one, `LocalCertificateAuthority` creates on the device:

- a CA certificate, `App Storm Local CA <date>`, valid for 10 years, with a critical
  name constraint that permits only `localhost.tirls.cn`;
- a server certificate for `localhost.tirls.cn` (P-256, `serverAuth`), valid
  for one year and re-issued from the same CA 30 days before it expires.

Both private keys are stored in the device keychain with
`afterFirstUnlockThisDeviceOnly`: they are never synced, backed up or exported.
Because of the name constraint, the CA could not vouch for any other website
even if its key leaked.

The user installs and trusts the CA once: Settings → Install Certificate opens
the CA file in Safari, iOS offers it as a profile to install, and full trust is
enabled in Settings → General → About → Certificate Trust Settings. Settings in
App Storm shows the certificate's name.

A new CA is created only when the stored one is missing, expired, or was made
for another host name. That happens after reinstalling App Storm or erasing the
device, and then the new CA must be installed and trusted again.

## Changing the host name

`LocalCertificateAuthority.hostname` is the only place the host appears. The
host needs a public A record pointing to `127.0.0.1`; changing it creates a new
CA on the next launch.

## Before 4.3

Earlier versions bundled a leaf certificate and key for `localhost.qaq.wiki`,
issued by "Asspp Local Installation CA" of the original Asspp project, whose CA
key was held by its author. That certificate expires on 2027-10-20 and could not
be renewed here. Remove that profile from Settings → General → VPN & Device
Management after upgrading.

## Release checks

Release builds explicitly clear `DEVELOPMENT_TEAM`, disable developer signing,
and `Resources/Scripts/check.release.privacy.py` checks the IPA for personal
build paths, provisioning profiles, developer signing identities and personal
certificate subjects before publishing.
