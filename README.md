# HouseSplit

Split groceries, Ubers, rent and bills with the people you live with.

## Download

**Android:** open the [latest release](../../releases/latest) and download `HouseSplit.apk`.
On the phone, tap the file, allow installing from that app when asked, then tap **Install**.
Google Play Protect may warn about an unknown app — tap **More details → Install anyway**.

**iPhone:** not on the App Store yet; it can be installed from a Mac with Xcode (see `ios/`).

## What it does
- Accounts with @usernames, so friends can find each other
- Groups, expenses and settling up, with balances synced online (Supabase)
- Pick who paid and who shares each expense
- Categories detected automatically from the description
- Scan a receipt photo and split it item by item (on-device text recognition)
- Spending charts by day, month and year

## Code
- `index.html` — the whole app (plain JavaScript), shared by Android, iPhone and web
- `android/` — Android app (Kotlin + WebView, ML Kit text recognition)
- `ios/` — iPhone app (SwiftUI + WKWebView, Apple Vision text recognition)
- `supabase-accounts.sql` — database tables and access rules
- `SETUP.md` — setup and build steps
