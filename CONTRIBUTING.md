# Contributing to Hushsignal

Use a bug, compatibility or feature issue for ordinary feedback. Use [private reporting](SECURITY.md) for security concerns. Keep reports text-only. Use fictional inputs and generic labels such as Camera A. Never include URLs, usernames, passwords, tokens, cookies, addresses, server configuration, camera names, footage, audio, screenshots, logs, test bundles or device identifiers.

## Reproduce locally

1. Use a dedicated iPhone Simulator and **Try offline demo**. Check whether the problem also occurs with the local fixture.
2. Follow [Local tests](GUIDE.md#local-tests). The fixture binds to loopback, creates short-lived credentials and uses synthetic audio and video. Never enter a real password or connect tests to a household system.
3. Describe what you did, what you expected and what you saw. Include app build, iOS, Frigate and go2rtc versions when known, proxy type and codec names. Note whether the device is physical or simulated. Describe interruptions, network changes and recovery in words.
4. For a change, include a focused regression and run the serial suite. Identify any untested hardware behavior. If you change project structure, edit `project.yml` and regenerate with XcodeGen. Preserve the shared scheme.

## Before committing

Review the staged paths and diff locally. Exclude signing material, build products, local settings, diagnostic recordings and non-synthetic media. Use a private or no-reply Git author address if appropriate. Review any generated asset and document its origin. Keep test output muted at app level. Never change system volume in a test.

Run a local secret scanner in redacted mode. With Gitleaks installed, check every intended Git ref and the exact source export. Stage only the files you intend to share. Do not upload the working directory or a scanner report. Stop and notify the maintainer privately if anything sensitive appears.

```sh
gitleaks git --redact=100 --log-opts="--all" --ignore-gitleaks-allow
out=$(mktemp -d)
git archive HEAD | tar -xf - -C "$out"
gitleaks dir --redact=100 --ignore-gitleaks-allow "$out"
```

A clean scan cannot identify all sensitive text or private media. Check author metadata, fixture provenance, links, paths, dependencies and assets manually as well.
