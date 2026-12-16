# Notifications from the Mac, through your iCloud

Approved by Michael on 16 Dec 2026, with the five decisions below as recommended; not built. The mockups are [page 14](mockups/assistant-notifications.html). It replaces page 8's lock-screen notification and page 7's Notifications section, and the earlier design call 9. Page 8's Live Activity remains an open question in the README.

**Decided (16 Dec 2026):** notifications go through the person's own iCloud. The Mac saves a small record in their private CloudKit database. A CloudKit subscription, made by the iPhone, makes Apple push it, and iOS shows it without waking the app. There is no server of ours.

## What counts as waiting on you

It counts only what the Mac already counts and the phone can act on. Each item is per Mac.

| Kind | Where the Mac has it | In words |
| --- | --- | --- |
| A pull request ready to merge | `pull_request_answers` row whose `answer` is ready ([pull-requests.md](pull-requests.md), part B) | "merge tidepool #221" |
| A question | An Inbox `Attention` with the human that is not a permission, including a hand check (`hand_check`) and a child's escalated question | "answer 2 questions" |
| An approval | An Inbox `Attention` with `is_permission`: publish, merge, retarget, permission, repository | "approve 1 publish" (or merge, and so on) |
| A note from Wiffletree | A workspace note in the Inbox, such as "A phone was paired" | "read 1 note" |

What is left out, and why:

- **Blocked work counts only once it asks you.** A blocked ticket is its coordinator's until the coordinator asks in the Inbox; then it is a question. A question still with a parent coordinator (`route` with the parent) is not yours yet.
- **Held, Look again and Not said pull requests** don't count, as on page 12. Neither do failed checks or conflicts.
- **The Assistant's own decision cards (`ask_human`)** don't count yet. A phone's snapshot leaves out the Assistant's conversation, so the phone can't show or answer them. They join when the phone can (see "Not settled").

The total is the same number as the Inbox badge (call 29). A notification never says more is waiting than the badge would.

## What is sent, and when

There are two kinds of notification, both from one Mac.

### The morning summary

- It is sent once a day at the summary time, by default 8:00 in the phone's time zone, which the phone tells the Mac.
- It is sent only if something waits. An empty summary is not something you can act on.
- It is written from what waits at that moment, not from what happened overnight.
- A Mac asleep or off at 8:00 sends it when it wakes, until 12:00. After 12:00 that day has no summary, and nudges carry on.
- It replaces that Mac's earlier notification on the lock screen (see "Bundling").

> **Today on Studio Mac**
> Merge tidepool #221 · answer 2 questions · approve 1 publish

With more than two pull requests ready, it says "merge 3 pull requests". Kinds come in a fixed order: merge, answer, approve, read.

### Nudges

A nudge says that something new waits.

- **A short wait first.** The Mac waits 10 minutes after the first new item, so that a burst becomes one nudge. Anything settled in those 10 minutes, such as answered on the Mac, is dropped. If nothing new is left, nothing is sent.
- **At most one an hour per Mac.** What starts waiting within the hour goes into the next nudge.
- **Not while you're there.** A Mac skips the nudge while you are using it (input in the last 5 minutes) or while one of your paired devices is connected to it with the app open. Those items aren't new to you, and they don't come back later.
- **Quiet hours,** by default 20:00 to 8:00, send no nudges. What starts waiting then is announced when they end: by the morning summary when one is due that morning, and otherwise by a nudge at the end of quiet hours, under the same rules as any nudge.

> **Studio Mac · 3 new**
> A question in Station map, a publish to approve in Tide alerts and tidepool #221 to merge · 5 wait in all

A single new item names it: "**Station map has a question** · On Studio Mac · 4 wait in all".

### Bundling

**A Mac has one notification on the lock screen: its newest.** Every summary and nudge from a Mac has the same collapse id, the Mac's key id ([`collapseIDKey`](https://developer.apple.com/documentation/cloudkit/cksubscription/notificationinfo-swift.class/collapseidkey)), so a new one replaces the one before rather than adding to the stack. A nudge therefore names what is new and says how many wait in all, so that nothing the summary said is lost: "· 5 wait in all". The Notification Service Extension also sets a thread id per Mac, so two Macs' notifications stand apart.

The Mac keeps one record per device in iCloud and writes over it. iCloud never holds a history.

**Decision 5, when (approved):** a summary at 8:00 every day, sent only when something waits. A nudge comes 10 minutes after something new starts waiting, at most once an hour, and replaces that Mac's last notification. No nudge comes while you're at the Mac or in the app. Quiet hours run from 20:00 to 8:00, and what starts waiting then waits for the summary. On a morning with no summary, because it is off or not a summary day, the first nudge after quiet hours announces it instead.

## Where a tap takes you

Each notification carries the Mac's key id and, for a single item, the item's id, both sealed (decision 2). Outside the seal a record has only a random id per Mac and device, its `slot` (see Privacy).

| Notification | Opens |
| --- | --- |
| A summary | That Mac's Inbox, Needs you, switching to that Mac if another is shown |
| A nudge for one question or approval | That Mac's Inbox, scrolled to that card, outlined for a moment |
| A nudge for one pull request | That Mac's Inbox, at Ready to merge, that row outlined |
| A nudge for several | That Mac's Inbox, Needs you |
| The fallback text (it couldn't be opened) | The Inbox of the Mac it names, or Hosts if it names none |

The Inbox loads from the Mac over your own network, as always. The notification is only the doorbell.

- **Already settled** (answered or approved on the Mac meanwhile): the Inbox opens with one line at the top, "Answered on Studio Mac at 9:12", and the rest as usual. The line goes when you scroll or leave.
- **Not connected:** the Inbox's own not-connected state. Nothing from the notification is shown as if it were current.
- **A Mac this iPhone no longer pairs with:** the fallback text, which says to remove this iPhone on that Mac (see "Several Macs").
- **Face ID for Control** asks only when you act, as on page 10. Opening from a notification never prompts.

## Settings

The Mac sends, so the settings are the Mac's, kept per paired device. The phone shows them and changes them over the paired connection. Any paired device sets its own, View only included, because they change nothing on the Mac but what it sends to that device.

**On the phone,** under Settings › Notifications, there is one section per paired Mac:

- Morning summary: on or off, the time, and Every day or Weekdays.
- Nudges: on or off.
- Quiet hours: on or off, from and to.
- One line of state: "Sent through your iCloud · last at 8:00", or what stops it and what to do.

When iOS has notifications off for Wiffletree, the page says so first and offers Open iOS Settings. A Mac that isn't connected shows its last saved settings, read only: "Connect to Studio Mac to change these." An older Mac says "Studio Mac's Wiffletree doesn't send notifications. Update it on that Mac."

Turning a Mac on for the first time asks iOS for permission, if it hasn't been asked, and then sets up sealing (decision 2) and the subscription. The Paired screen's notification switch (page 1) does the same for the Mac just paired.

**On the Mac,** under Settings › Notifications:

- How it sends: "Signed in to iCloud as the same account as Robin's iPhone" with a check, or what is wrong and where to fix it.
- Per paired device: the same settings, the last sent, and Send a test.
- Nothing more. A device that hasn't turned notifications on is listed as Off, and only that device can turn them on, since only it can make the subscription and the key.

## Several Macs, a Mac that's off, a phone offline, older versions

- **Several Macs.** Each Mac sends its own summary and nudges, titled with its name, with its own settings and quiet hours. There is no merged summary: no Mac knows another's Inbox, and the phone isn't awake to merge them. iOS stacks each Mac's notifications apart.
- **Several devices.** The Mac writes one record per device that turned notifications on. Each device's subscription matches only its own device id, so settings stay per device. The helper writes only to the iCloud account the Mac is signed in to, so an iPhone on another Apple ID gets no notifications from that Mac.
- **Removing a Mac on the phone** deletes that Mac's records and the key it sealed with. A Mac that still sends, because it wasn't told, writes what the phone can no longer open, so the phone shows "From a Mac this iPhone no longer pairs with. Remove this iPhone on that Mac to stop these." Removing the device on the Mac stops sending at once.
- **A Mac that's off or asleep** sends nothing, as nothing else can. It is late, not lost: the summary follows on waking until 12:00. A nudge for what started waiting meanwhile follows on waking too, once the 10-minute wait has passed. The phone's Settings shows when it last sent. Nothing tells you that a Mac is off; nothing could.
- **A phone offline for a day.** Apple keeps only the newest notification for an offline device ([Sending notification requests to APNs](https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns)), so the phone gets the latest summary or nudge when it comes back, not a day of them. That is what we want. The records in iCloud are written over, so nothing piles up.
- **An older host** offers no `notifications` capability in `Hello`. The phone says so in that Mac's section and offers no switch.
- **An older app.** An app from before notifications has no subscription, so it gets nothing. An app whose extension can't open a record, because its format is newer or its key is missing, shows the fallback text, which is in the subscription itself: "Something new waits for you in Wiffletree." It never shows a sealed record's raw fields.

## How the Mac writes to your private iCloud

The host is Rust, there is no server of ours, and the Mac may have no iCloud account. Apple's [server-to-server keys](https://developer.apple.com/library/archive/documentation/DataManagement/Conceptual/CloudKitWebServicesReference/SettingUpWebServices.html) reach only a container's public database, which would publish to everyone, so they are out. Two ways remain.

Both share these steps:

- An iCloud container, for example `iCloud.com.vyttle.wiffletree`, made in the Developer account (Vyttle's Apple Developer Program membership) and enabled for the iPhone app, with the CloudKit capability. That adds the push entitlement ([`CKQuerySubscription`](https://developer.apple.com/documentation/cloudkit/ckquerysubscription)).
- A record type `Notice` in a zone per Mac, named with a random id, one record per device. Its fields are `device` (queryable), `slot` (a random id made when the device turns notifications on for that Mac, and the collapse id), `sealed` (the text, decision 2) and `v` (the format). The schema is deployed to Production in CloudKit Console.
- The iPhone makes a query subscription for `Notice` where `device` is its own id, firing on create and update. Its notification info has a fixed alert ("Something new waits for you in Wiffletree"), [`shouldSendMutableContent`](https://developer.apple.com/documentation/cloudkit/cksubscription/notificationinfo-swift.class/shouldsendmutablecontent), [`desiredKeys`](https://developer.apple.com/documentation/cloudkit/cksubscription/notificationinfo-swift.class/desiredkeys) `sealed` and `slot` (at most three keys), and `collapseIDKey` `slot`.

### A · The iPhone hands the Mac a web token; the Mac calls CloudKit Web Services

The iPhone runs [`CKFetchWebAuthTokenOperation`](https://developer.apple.com/documentation/cloudkit/ckfetchwebauthtokenoperation) with the container's API token and sends the web token and the API token to the Mac over the paired connection. The host calls `records/modify` on `api.apple-cloudkit.com` for the private database, with `ckAPIToken` and `ckWebAuthToken` ([Accessing CloudKit using an API token](https://developer.apple.com/library/archive/documentation/DataManagement/Conceptual/CloudKitWebServicesReference/SettingUpWebServices.html); Apple's worked example is [Changing access controls on user data](https://developer.apple.com/documentation/cloudkit/changing-access-controls-on-user-data)).

- **Needs:** the container, an API token for it per environment (made in CloudKit Console, shipped in the iPhone app, and identifying only the container), and HTTPS from Rust. The Mac needs no iCloud account, no entitlement and no change to its signing.
- **Tokens:** Apple's page says a web token is "short-lived and expire[s] after a single use". That each response returns a new token, and that a token lapses 30 minutes after it is made, is quoted from the archived Web Services reference; it isn't on the page linked here, so both proofs check it. So the Mac must make a request at least every 30 minutes, for example a cheap `users/current` every 20 minutes, and keep the newest token.
- **What is lost when they do:** everything, until the iPhone next connects to that Mac and hands over a new token. The chain breaks when the Mac sleeps more than 30 minutes, which is every night: the host lets the Mac sleep when no agent works (`power.rs`). It also breaks when the Mac restarts or quits, when the network is down for 30 minutes, or when a response is lost, since the old token is spent and the new one never arrives. So the morning summary, the notification that matters most, would rarely arrive. The iPhone can hand over tokens when the app opens and in background refresh, which iOS runs when it likes.
- **Also at risk:** developers report that with [Advanced Data Protection](https://support.apple.com/guide/security/advanced-data-protection-for-icloud-sec973254c5f/web) the private database answers `ACCESS_DENIED` over the web unless "Access iCloud Data on the Web" is on ([forum report](https://developer.apple.com/forums/thread/723945)).
- **Proof first (about an hour):** make a scratch iPhone app with the container and the subscription, fetch a token and print it. On a Mac, with `curl`, save a `Notice` with it, and see the notification arrive. Then check five things: the response carries a new token; the old one is refused; the new one still works after 31 idle minutes (expected: no); it works with Advanced Data Protection on and web access off; and a Mac with no iCloud account can do all of this.

### B · A small signed Swift helper on the Mac uses CloudKit

A helper app inside Wiffletree.app, at `Contents/Helpers/Wiffletree Notices.app`, saves the records with the CloudKit framework, as the Mac's iCloud account. The host starts it and sends it one JSON line per record on stdin; it answers on stdout.

- **Needs:** a macOS App ID for the helper with the iCloud (CloudKit) capability and the same container. A Developer ID provisioning profile embedded in the helper, since iCloud is an entitlement a profile must allow ([TN3125](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles); [capabilities by distribution](https://developer.apple.com/help/account/reference/supported-capabilities-macos)). The entitlements `com.apple.developer.icloud-container-identifiers`, `com.apple.developer.icloud-services` (CloudKit) and `com.apple.developer.icloud-container-environment` set to Production. Signing it with Developer ID inside Wiffletree.app and notarizing them together, which adds the profile to `release.yml`. The Mac signed in to iCloud **with the same Apple ID as the iPhone**.
- **The same account:** at setup the iPhone sends its user record name for the container, and the helper compares it with its own (`CKContainer.userRecordID()`). If they differ, nothing is sent, and both the Mac and the phone say so.
- **Tokens:** none. It uses the Mac's iCloud session, which survives sleep, restarts and lost networks. It is a native client, so Advanced Data Protection doesn't block it.
- **What is lost, and when:** sending stops when the Mac signs out of iCloud or into another account. The helper watches the account status and says so on both sides. A local or ad-hoc build has no entitlement and sends nothing; only signed releases, the beta included, can. A record that fails to save is tried again while the Mac is awake.
- **Proof first (about two hours):** a 50-line helper app, signed with Developer ID and a profile for the container, run from a Rust or shell parent outside Xcode on a Mac signed in to the test Apple ID. It saves a `Notice`, and the scratch iPhone app's subscription shows it. Check four things: it works launched by a parent process rather than Finder; it still works after a night's sleep; it fails plainly when signed out; and the two user record names match. Then check the two premises the design rests on. First, save into two zones, one per Mac, and see that one subscription with no zone fires for both; if it doesn't, the iPhone makes one subscription per Mac. Second, see that a web token from the scratch app is refused after 31 idle minutes, which is why B was chosen over A; if tokens last, A is worth a second look.

### Decided: B

The morning summary comes after a night's sleep, which is exactly when A has lost its token. B needs the Mac signed in to the person's iCloud. If a Mac can't be, that Mac doesn't send, and says why. A as a second way for such a Mac is possible later, and would work only while that Mac stays awake and the phone keeps opening the app.

**Decision 1, how the Mac writes (approved):** a small signed helper inside Wiffletree on the Mac, which needs that Mac signed in to your iCloud. The other way is a token the iPhone hands to the Mac. It needs no iCloud on the Mac, but it stops whenever the Mac sleeps more than 30 minutes, until you open the app. A summary after a night's sleep would rarely arrive.

Not taken: a CloudKit share from the iPhone's account to a Mac signed in to another Apple ID. It would need the helper and an account anyway, and whether a share's changes reach the owner's subscription as alerts is untested.

## Privacy

Notification text is in iCloud while its record lives, in Apple's push service on the way, and on the lock screen. Three decisions follow.

### What a notification may say

The earlier rule stands: no ticket or pull request title, no question or card text, no reason, no hand check text and no agent's words. Those are long, can change after sending, and an agent's words on the lock screen could pass for Wiffletree's own. Allowed:

- the Mac's name;
- the project's name, and the repository with the pull request number;
- what kind of item, and how many;
- the time.

**Decision 3, what a notification may say (approved):** the Mac's name, the project, the repository and pull request number, and what kind and how many. Never a title, a question, a reason, a hand check's text or an agent's words. Without sealing, it would be the Mac's name, the kinds and the counts only.

### Sealing the record

When notifications are turned on for a Mac, the iPhone makes a 256-bit key and sends it to the Mac over the paired connection. On the iPhone, the key is kept in a Keychain group shared with the Notification Service Extension, on this device only. On the Mac, it is kept in the Keychain. The Mac seals the text, the tap target and the thread id with AES-GCM into `sealed`, using the record's id and format as associated data. The subscription's own alert is the fixed fallback, with `mutable-content`. The [Notification Service Extension](https://developer.apple.com/documentation/usernotifications/unnotificationserviceextension) opens `sealed` and fills in the text before iOS shows it. If it can't, because of a missing key, a newer format or the time limit, the fallback shows.

- iCloud, and Apple, see only the fallback, the device id, the slot and ciphertext. The slot and the zone stay the same from one notification to the next, so they can tell that notices come from the same Mac, though not which Mac.
- CloudKit's own [encrypted fields](https://developer.apple.com/documentation/cloudkit/encrypting-user-data) are not used: their keys are the account's, so a Mac without that account could not write them, and a push can't carry them.
- A new key is made each time notifications are turned on again for a Mac, and when the phone removes a Mac.

**Decision 2, seal what's in iCloud (approved):** yes. The Mac encrypts the text with a key only your paired iPhone has, and the iPhone fills it in as it arrives. iCloud and Apple see only "Something new waits for you in Wiffletree", which is also what shows if the iPhone can't open it.

### iOS's Show Previews

iOS has its own setting, Settings › Notifications › Show Previews (Always, When Unlocked or Never), for every app or one. On an iPhone with Face ID, When Unlocked is the default: on the locked screen a notification shows the app and a placeholder, and the text appears once the iPhone recognises its owner. We set the placeholder ([`hiddenPreviewsBodyPlaceholder`](https://developer.apple.com/documentation/usernotifications/unnotificationcategory/hiddenpreviewsbodyplaceholder)) to "Something waits for you". The phone's Notifications page says where the setting is, in one line, without a switch of our own.

**Decision 4, lock screen (approved):** leave it to iOS's own Show Previews, which on a Face ID iPhone is When Unlocked by default. Locked, it shows "Wiffletree · Something waits for you". There is no setting of our own.

## What the host needs, later

This is for the build tickets, and none of it is built.

- A `notifications` capability, and commands for a device to read and set its own settings and to hand over its key, its user record name and its time zone.
- Each new device command listed by its class in the paired-device fuzz lists, `crates/workspace-host/tests/fuzz_remote/paired.rs`. A device sets its own notifications at View only too, so these commands go in `VIEW_ONLY`. Otherwise the fuzz target treats them as refused at that level and fails.
- A per-device schedule, and the bundling rules above, from the Inbox and `pull_request_answers` counts it already keeps.
- The helper (B), and its signing in `release.yml`.
- Nothing of a card, a hand check or an agent's words in a record, an event or a log, sealed or not.

## Not settled

- **The proofs.** Neither A's token lifetimes nor B's helper launched by a Rust parent has been run. B also depends on Apple's capability table allowing iCloud for Developer ID, which the proof confirms.
- **The Assistant's decision cards** are not in a phone's snapshot. Whether the phone should show and answer them, so that they can count, is a host question.
- **"You're at the Mac"** assumes the host may read how long the Mac has been idle. If it may not, nudges are skipped only while the app is open on a device.
- **Live Activity** (page 8) still has no sender. CloudKit can't update one.
