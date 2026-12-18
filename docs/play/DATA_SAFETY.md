# Tinker: Play Console answers once real ad networks are on

These are draft answers for Bassel to check and submit himself in Play Console
(App content). Claude doesn't submit declarations. They apply from the release in which a real ad network
(AdMob or any network on the admin console's Ads tab) is switched on with test ads off. Until then, the
answers in docs/play/LISTING.md stand.

Each network's own SDK documentation lists what it collects. Check the networks you actually turn on
against their current "Google Play Data safety" pages before you submit, because networks change these
lists. The rows below are the union for the ten networks on the Ads tab, as those pages described
them when this was written. Remove the rows for networks you don't use.

## Ads (App content → Ads)

- **Does your app contain ads?** Yes.

## Target audience and content (App content → Target audience and content)

- **Target age groups:** 13–15, 16–17, 18 and over. Do not tick any group under 13.
- **Could the app unintentionally appeal to children?** Answer honestly. The cartoon art may make
  Google ask. If it does, the reply is that the game is designed for teens and adults, that ads are
  capped at Teen (T) content, and that the app isn't in the Families programme.
- **Families programme:** don't join. Joining would limit you to Families-certified networks and to
  family-safe settings on every ad request.
- The admin console's Ads tab holds the matching switches: minimum age 13, Families off, max ad
  content rating T, non-personalised ads when the age is unknown (on, and the game asks no age, so this
  covers every player), and non-personalised ads under 18.

## Advertising ID (App content → Advertising ID)

- **Does your app use an advertising ID?** Yes, once an ad SDK is in the build. The ad SDK adds the
  `com.google.android.gms.permission.AD_ID` permission. Purpose: advertising or marketing, and analytics
  (frequency capping and fraud prevention by the network).

## Data safety (App content → Data safety)

General answers:

- **Does your app collect or share any of the required user data types?** Yes.
- **Is all of the user data collected by your app encrypted in transit?** Yes.
- **Do you provide a way for users to request that their data is deleted?** Yes. Use the in-app
  "Delete my data" and the contact email on the /privacy page.
- **Is data sold?** No.

Rows to add or change, on top of the table in LISTING.md:

| Play category → type | Collected | Shared | Who | Purpose | Optional? |
|---|---|---|---|---|---|
| Device or other IDs → advertising ID | Yes | **Yes** | ad networks switched on | Advertising or marketing, Analytics, Fraud prevention | Required while ads are shown |
| Location → Approximate location (from IP address) | Yes | **Yes** | ad networks | Advertising or marketing, Fraud prevention | Required |
| App activity → App interactions (ad views, clicks, rewarded completions) | Yes | **Yes** | ad networks | Advertising or marketing, Analytics | Required |
| App info and performance → Crash logs, Diagnostics | Yes | **Yes** | ad networks (SDK crash and performance reports) | Analytics, App functionality | Required |
| App info and performance → Other app performance data (device model, OS, app version) | Yes | **Yes** | ad networks | Advertising or marketing, Analytics | Required |
| App activity → Other actions (friends added through friend codes) | Yes | No | (Tinker server only) | App functionality | Optional |
| Personal info → Other info (country picked for country boards) | Yes | No | (Tinker server only) | App functionality | Optional |

Notes:

- "Shared" means data leaves for a third party. Ad SDKs send these fields straight to their networks,
  so the networks count as third parties. Google treats data that an SDK collects as collected by
  your app.
- Tinker's own server stores no advertising ID and sends no player data to ad networks. The rows above
  come only from the SDKs inside the app.
- Purchase history stays as it is in LISTING.md. Google Play Billing and Stripe don't count as
  sharing under Play's service-provider rule.
- Non-personalised ads still collect the IDs above for frequency capping and fraud prevention, so the
  rows stay even with the non-personalised switch on.

## Each network's sign-up (yours to do in each network's dashboard)

For each network you switch on:

1. Create the account and accept its terms.
2. Add the app (package `my.otono.tinker`) and the ad units per placement (rewarded, interstitial,
   banner, app open).
3. In the network's own settings, set the maximum ad content rating to Teen, or the closest
   setting it offers, and mark the app "not child-directed".
4. Paste the public IDs into the admin console: Ads tab → Networks → that network.
5. Put any reporting or server-to-server key in Secret Manager under the name the Ads tab shows (for
   example `AD_UNITY_S2S_SECRET`). Use the database only if you turned on "allow keys in the database".
6. Leave "Test ads" on until a test device has shown a real fill. Then turn it off.

AdMob also needs `app-ads.txt` on the developer website listed in Play Console, with the line that
AdMob shows you. Each mediation network has its own line. Add one line per network you turn on.
