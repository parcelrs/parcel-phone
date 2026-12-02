<p align="center"><img src="assets/banner.png" alt="Parcel for iPhone: your agents on your phone, paired with Parcel on your computer through your own relay"></p>

# Parcel for iPhone

The phone side of [Parcel](https://github.com/parcelrs/parcel)'s companion: send prompts to the agents running in
Parcel on your Mac, read what they say, answer their questions, start a new agent, and switch a tool's account
when a limit runs out.

It talks to Parcel through a relay **you run yourself** (the
[setup guide](https://github.com/parcelrs/parcel/blob/main/relay/README.md) goes from `cargo build` to a paired
phone). Every message is encrypted end to end (AES-256-GCM) with the key from pairing; the relay carries bytes it
can't read. The key is kept in the Keychain. There is no cloud, no account and no default server.

## Build

You need Xcode 16 or later (iOS 17 and up) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
xcodegen generate
open ParcelPhone.xcodeproj
```

In Xcode, pick your own team under **Signing & Capabilities** for both targets, `ParcelPhone` and
`ParcelPhoneNotify`. (From the command line: `DEVELOPMENT_TEAM=<your team id>` on the `xcodebuild` line.)

The bundle identifiers in `project.yml` (`com.insya.parcel.phone` and `.notify`) belong to the team that publishes
the app. To run your own build, change them, and `bundleIdPrefix`, to identifiers of your own team. The keychain
group both targets share is built from your team's prefix, so it needs no change.

## Pair

In Parcel on your Mac: **Settings › Phone › Pair a phone**, then scan the code, or paste the link.

## Push notifications

Optional. An alert when an agent waits for you, with the app closed, goes through Apple's push service from your
relay. Apple ties a push key to one developer team and its apps, so it works only when the relay's key comes from
the team that signed this app (see the relay guide, *Push notifications*). Without it the app works fully while it
is open.

## License

[MIT](LICENSE) © Insya
