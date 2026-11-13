# Lollipop iOS distribution readiness

## Checks implemented

- The native iOS frontend builds without Dynarmic CPU JIT, native shader JIT, GDB, or RPC. FastInterp is forced on.
- The upstream built-in crypto key blob is excluded from the iOS app; console keys and system content must be user-supplied.
- MoltenVK is statically linked. Its download and cached archive are checked against a pinned SHA-256.
- Packaging verifies app identity/channel, arm64 platform, usage descriptions, assets, privacy manifest, resources, absence of host-local dynamic-library paths, and selected JIT/debug/private API symbols.
- The icon catalog includes an opaque 1024px marketing icon and iPhone/iPad sizes.
- A required-reason privacy manifest declares local preferences, file metadata, elapsed-time measurements, and disk-space use.
- Network tokens migrate from preferences to Keychain. Lobby requests use ephemeral NSURLSession networking with HTTPS and system certificate trust. Camera, microphone, and local-network permission descriptions describe actual features.
- Unused notification permission prompts were removed.
- The app bundles a privacy explanation and dependency notices; configured publisher privacy/support/source URLs appear in About.
- Multiplayer has host moderation, local chat blocking, user-defined chat filtering, chat hiding, and report export. A configured support URL links to the publisher's reporting process.
- Xcode scheme/install settings and a signed archive helper are provided. App Store validation mode rejects missing publisher URLs.

## Publisher requirements still outstanding

A source audit cannot guarantee Apple acceptance. Before App Store submission:

1. Register the bundle ID and configure the Apple Developer team, distribution certificate, profiles, and App Store Connect record. Validate/export the signed archive with Xcode Organizer.
2. Publish real public support/reporting and privacy-policy pages. Configure their URLs. Establish a process that receives and responds to user reports; exportable local reports alone do not establish staffed moderation.
3. Complete the App Privacy labels based on the selected multiplayer/lobby infrastructure. User-selected rooms receive network addresses, nicknames, emulated console identifiers, game metadata, chat, and gameplay traffic. No developer advertising/analytics service is included.
4. Complete the encryption/export-compliance questionnaire for the actual distribution. The project does not invent an exemption classification.
5. Verify copyright/license/distribution rights for all bundled dependencies and materials, including GPL obligations and the applicable distribution terms. Preserve complete corresponding source for distributed builds. No Nintendo games, firmware, or keys are included.
6. Test launch, representative homebrew/gameplay, Files access, microphone, all cameras, physical controllers/hotkeys, background/resume, save/load, applet cancellation, multiplayer/reporting, and AirPlay/external displays on supported physical devices. Supply reviewer instructions and any required hardware demonstrations.
7. Complete the age rating, screenshots, description, support information, and other App Store Connect metadata.

The unsigned release IPA is a testing/re-signing artifact, not proof of successful App Store validation. The GitHub workflows have not been executed remotely by the local audit.

## Primary references

- [Apple App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
- [Apple privacy manifest documentation](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files)
- [Apple required-reason API categories](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype)
