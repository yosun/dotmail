# Optional Gmail connection on Apple Vision Pro

The sample mailbox and imported histories work offline. Gmail mode talks directly to Google and operates independently of the Mac app. Keep the Mac server bound to loopback.

## Configure a personal build

1. Choose your signing team and a unique bundle identifier for the Dotmail target in Xcode. In a dedicated Google Cloud project, enable the Gmail API, configure the consent screen and add your primary Gmail or Workspace address as a test user.
2. Register an **iOS** OAuth client against the exact bundle identifier of the signed app. Use Google's [client and URL scheme instructions](https://developers.google.com/identity/sign-in/ios/start-integrating). The app uses Apple's [system authentication session](https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession) and PKCE. No Google package, desktop client secret or Mac credentials are needed.
3. Create `Vision/Local.xcconfig` alongside `Settings.xcconfig` with both values from this client. Replace the illustrative prefix in each line. Keep the file out of source control.

   ```xcconfig
   GOOGLE_CLIENT_ID = 123456-example.apps.googleusercontent.com
   GOOGLE_REVERSED_CLIENT_ID = com.googleusercontent.apps.123456-example
   ```

4. Build and sign the app. Open the account settings in Dotmail, enter the Google primary address associated with your Dot and your exact `@dotmail.com` address, and connect. Choose that same Google account in the system sign-in sheet. Connecting replaces the current sample or imported workspace. Keep the original import if you need it again.

Gmail grants mailbox-wide read and send permissions. Dotmail requests only `gmail.readonly` and `gmail.send`, verifies the Google profile, and restricts mail in the app to the configured pair. Google classifies these as restricted and sensitive permissions. Review its [authorization requirements](https://developers.google.com/workspace/gmail/api/auth/scopes) before distributing a connected build.

## Behavior and limitations

- The app stores the refresh token in [device-only Keychain storage](https://developer.apple.com/documentation/security/ksecattraccessiblewhenunlockedthisdeviceonly). The access token lives in memory. Mail, notes, day stacks and local flags are stored separately on the device. Disconnect removes the local credential and resets the workspace. To revoke the grant at Google, remove the app under [Google Account connections](https://myaccount.google.com/connections).
- Use **Reconnect** to renew an expired grant for the same account and Dot while keeping your notes.
- Refresh and **Load older messages** fetch up to 15 matching Gmail results per page. Dotmail checks metadata before loading bodies. It skips messages with extra participants, ambiguous addresses, oversized messages and incoming mail without a matching Google DMARC verdict. Unsupported message bodies show a placeholder. Use Gmail for attachments, rich text, and complex or forwarded messages.
- The local archive accumulates matching messages. Archiving, marking read and peeling notes affect only this device. Refresh does not remove previously cached messages deleted in Gmail.
- Before replying, Dotmail verifies the thread metadata again. It sends only to the configured Dot with the [thread ID and reply headers](https://developers.google.com/workspace/gmail/api/guides/threads). A mixed-recipient thread, draft in the thread, or unverifiable message can block the reply. **Check Gmail Sent before retrying any uncertain delivery.** There is no automatic resend queue.
- Real authentication depends on a correctly configured Google project, Google acceptance of the iOS client and callback on visionOS, signing, and Keychain availability. The offline tests below never sign in or send mail.

## Offline service checks

From the repository root on macOS with Xcode installed, run

```sh
out=$(mktemp -d)
swiftc Vision/Live/GmailMail.swift Vision/Live/GmailAPI.swift Vision/Live/Tests/GmailChecks.swift -o "$out/GmailChecks"
"$out/GmailChecks"
xcrun --sdk xros swiftc -typecheck -target arm64-apple-xros2.0 Vision/Live/*.swift
```

The checks use fictional headers and in-memory HTTP responses to cover address filtering, MIME, reply threading, profile mismatch, pagination and single submission after a timeout.
