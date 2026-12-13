# Security and privacy

For a potential vulnerability, use **Security → Report a vulnerability** if private reporting is enabled. If that option is unavailable, ask the maintainer to enable a private channel without describing the issue publicly. Keep sensitive details out of ordinary issues, discussions and pull requests.

Report the affected app version, iOS and Frigate versions, expected behavior, observed impact and a minimal reproduction using only synthetic data. Do not send credentials, hostnames, URLs, IP addresses, cookies, tokens, camera names, captures, logs, diagnostic archives or configuration files. Do not test on systems without permission.

If you accidentally disclose a credential, revoke affected sessions, rotate the credential and notify the maintainer privately. Removing a public post or changing a later commit cannot retract existing copies.

Use a trusted HTTPS endpoint and an account scoped to the cameras you need. Check self-signed fingerprints independently. Hushsignal stores the established session in the device Keychain. See [playback and limits](GUIDE.md#playback-and-limits) for data handling and recovery limits.

This project is in beta. Report problems against the latest available build. No response time or fix deadline is guaranteed.
