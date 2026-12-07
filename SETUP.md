# Putting HouseSplit online

## 1. Create the database (Supabase, free)
1. Go to https://supabase.com and sign up (GitHub or email).
2. Click **New project**: name it `housesplit`, pick any database password (you won't need it again), and pick the region closest to you.
3. When it's ready, open **SQL Editor**, then **New query**. Paste everything from `supabase-accounts.sql` and click **Run**.
   Then go to **Authentication → Sign In / Providers**. Under **User Signups**, keep **Allow new users to sign up** on and turn **Confirm email** off. Click **Save changes**. Leave the **Email** provider enabled.
4. Open **Project Settings → API** (or the **Connect** button). Copy:
   - the **Project URL** (looks like `https://abcd1234.supabase.co`)
   - the **anon / publishable** key (NOT the `service_role` / secret key)
5. Give both to Claude, or paste them into `config.js` yourself.

## 2. Put it on the web (Netlify, free)
1. Go to https://app.netlify.com/drop and sign up.
2. Drag this whole `splitwise` folder onto the page.
3. You get a link like `https://something.netlify.app`. Open it on your phone and tap **Sign up**. Each housemate signs up too, then you find each other on **Friends → Add friends** by name, @username or email.
4. On each phone: open the link, then **Share → Add to Home Screen** (iPhone Safari) or **⋮ → Install app** (Android Chrome).

To update the app later, drag the folder onto your site's **Deploys** page in Netlify again.

## 3. Android app (.apk)
`HouseSplit.apk` in this folder is the Android app. Send it to an Android phone (WhatsApp, Google Drive, email or USB), tap it, allow "install unknown apps" for the app you opened it from, then tap **Install**.

To rebuild it after changing `index.html` (needs Android Studio installed):
```
cd android
JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home" ./gradlew assembleRelease
cp app/build/outputs/apk/release/app-release.apk ../HouseSplit.apk
```
Give each new version a higher `versionCode` in `android/app/build.gradle.kts` so phones accept it as an update.
