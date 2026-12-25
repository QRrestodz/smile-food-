# Smile Food — Review Checklist

Use this after trying the **mock server** (`node dev/mock-server.mjs` → <http://localhost:54321/>,
admin <http://localhost:54321/admin/>, login `admin@smilefood.test` / `smilefood123`) or after
going live with Supabase (see `SETUP-GUIDE.md`).

Tick what works; note anything that looks wrong (screenshot + the exact click path helps).

---

## A. Offline mode (empty `config.js` — must be unchanged from before)

Preview: `$env:PORT='54322'; $env:MOCK_STATIC_ONLY='1'; node dev/mock-server.mjs` → <http://localhost:54322/>

- [ ] Welcome screen opens, menu shows the original 14 categories / 93 dishes.
- [ ] Add a dish / choose size / add supplement → cart badge updates → checkout sheet totals correct.
- [ ] Order button still opens WhatsApp with the order message prefilled.
- [ ] Language switch EN / FR / AR works and Arabic is right-to-left.
- [ ] Old local edit mode `?edit=1` still appears and works.
- [ ] Delivery zones (3) with fees show and apply.
- [ ] No red errors in the browser console (F12).

## B. Customer site — cloud mode

- [ ] The menu loads (slightly after the page opens) and matches the admin menu.
- [ ] The local “edit” tools from `?edit=1` are hidden in cloud mode.
- [ ] Add a dish with a size + supplement → cart shows the right unit price.
- [ ] Sold-out dish: visible but the add button is disabled / can’t be added.
- [ ] Checkout: switch Delivery / Pickup — address + zone appear only for delivery; zone fee added to total.
- [ ] Empty name / bad phone / missing address → clear validation message, nothing sent.
- [ ] **Place order** → confirmation screen with order number `SF-YYMMDD-NNNN`, items, totals, address, private tracking code (with Copy) and **Track my order** button.
- [ ] Copy / open **WhatsApp** from the confirmation still works (extra channel).
- [ ] Close the confirmation → cart is empty; the homepage (welcome screen) has **no** tracking button.
- [ ] **Track my order** button in the menu header (under the phone buttons): wrong / unknown code → “No order found”; recent-order chip or pasted tracking code → status, steps, items, address shown.
- [ ] Opening the site with `?track=<code>` opens the tracking sheet directly on that order.
- [ ] While the tracking sheet is open, change the status in the admin → it updates by itself within a few seconds.
- [ ] Refresh the page → order history in “my orders” / recent orders still shows the order (stored on the device with its code).
- [ ] **Edit my order** (while Pending / Approved / Preparing): opens the cart sheet with “Edit my order” title and the order number; change quantity / notes / address → **Save changes** → returns to tracking with “Your order has been updated.”, an “✎ Edited” line under the order number and the new totals. Cancel restores the normal cart and leaves the order unchanged.
- [ ] After admin sets the order to **Out for delivery** → Edit button is gone on the next refresh; a forced edit shows “This order can no longer be edited…”.
- [ ] Repeat orders / double-tap **Place order**: only one order is created.
- [ ] Rapid repeated orders from the same phone → “Too many attempts…” / “You already have 3 active orders…” message (translated in EN / FR / AR).
- [ ] Refresh the page → order history in “my orders” still shows the order (stored on the device).
- [ ] Ordering closed (from Settings): customer sees the closed message + WhatsApp link, no order button.
- [ ] Test on a phone (or narrow window ~390 px): no horizontal scrolling, buttons reachable, sheets full-width.
- [ ] Arabic: tracking sheet, checkout and menu are RTL and readable (no cut-off labels).

## C. Admin — login & session

- [ ] `/admin/` (with trailing slash) opens the login card; brand colours look right.
- [ ] Wrong password → inline error, no crash.
- [ ] Correct login → Orders tab; header shows email, language buttons, bell, Sign out.
- [ ] Reload page → still signed in, same tab and language.
- [ ] Sign out → back to login; reload → still logged out.
- [ ] Arabic → whole dashboard flips RTL (orders, menu, settings, modals). French works too.
- [ ] No red errors in the console (F12).

## D. Admin — orders

- [ ] Empty state or seeded orders show: number, status chip, time, customer, phone, type (Delivery/Pickup), items with qty + supplements + line totals, subtotal, delivery fee, total, notes, address/zone (delivery only).
- [ ] Stats cards at top match the visible orders (waiting approval / in progress / orders today / delivered today).
- [ ] **Place a new order from the customer site (second browser window/tab)** → it appears in the admin within ~4–5 s, chime plays, bell count/Title updates, new card highlighted, toast appears.
- [ ] Bell button mutes/unmutes the sound (and remembers the choice after reload).
- [ ] Status flow on a **delivery** order: **Approve → Start preparing → Out for delivery → Delivered**. Buttons offered at each step make sense; done orders move out of Active.
- [ ] Reject: opens a small modal asking for a reason → order moves to History, customer tracking shows the rejection + note.
- [ ] Status flow on a **pickup** order: Approve → Preparing → Picked up (Delivered). It never offers “Out for delivery”.
- [ ] Customer tracking screen reflects each step (within a few seconds while open / on refresh).
- [ ] Filter chips: Active / Pending / History / All show the right sets; search by number, name, phone filters live; emptying the box restores the list; Refresh reloads.
- [ ] **Print** opens the print dialog with a clean receipt (number, type, date, customer, phone, address, zone, items, subtotal, fee, total, notes, payment: cash on delivery).
- [ ] **WhatsApp** button opens a chat with that customer's number prefilled.
- [ ] **Delete history**: button next to Refresh opens the panel with Today / A week / All and a tick-list of orders; picking a period counts the orders (and warns if active orders are included), ticking orders disables the period; Delete opens the confirmation panel with **No** and **Hold to delete** (“orders will be moved to the trash”).
- [ ] Holding **Hold to delete** shows the red fill while pressed; releasing before 3 seconds cancels and nothing is deleted; holding the full 3 seconds moves the orders to the **Trash** (they disappear from the list and stats; the Trash tab badge shows the count; a toast says “moved to the trash”). Test Today, A week, All, and individual selection / Select all. Arabic/French labels fit. No console errors.
- [ ] **Trash tab**: shows the deleted orders with items, customer, totals, “🗑 deleted <time>” and a lead explaining “kept for 3 days, then permanently removed”. **Restore** puts the order back into Orders (tracking works again) and removes it from the Trash; **Delete forever** (single) and **Empty trash** ask for the 3-second hold, then remove the orders permanently and toast the result. Edit badge “✎ Edited” shows on trashed / restored orders that the customer edited.
- [ ] Customer site: a trashed order can’t be tracked (shows “No order found”); after Restore it can be tracked again.
- [ ] Edited order: customer edits it → admin card shows “✎ Edited · <time>” and a toast “Order … was modified by the customer.”; the new items/notes/total appear within ~4 s.
- [ ] Refresh the page / close & reopen → order list, trash and counts are still correct.

## E. Admin — menu tab

- [ ] Left column lists all categories with emoji and dish counts; selecting one shows it on the right.
- [ ] Category ▲▼ reorder → order changes in the list and on the customer site after refresh.
- [ ] Add category (emoji, EN/FR/AR name, optional description) → appears in list + customer site; note ⚠ empty translations fall back.
- [ ] Edit category → opens prefilled, saving updates the customer site.
- [ ] Hide category (eye) → category and its dishes disappear on the customer site; show again → they’re back.
- [ ] Delete category → confirm dialog (mentions dishes) → gone from list and site.
- [ ] Dish table shows every size column (S/L/XL…) for the group; **edit a price inline** → saved; invalid value (letters / negative / empty) is rejected and the field reverts.
- [ ] Sold-out toggle → tag appears in admin; customer sees the dish but can’t add it; back in stock → can add again.
- [ ] Sold-out dish → edit dish modal → checkbox reflects it; hiding a dish works the same way.
- [ ] Add dish: group, emoji, EN/FR/AR name, optional note, ingredient labels or free-text line, prices per size → appears on the customer site.
- [ ] Edit dish: prices, name, labels updated on customer site.
- [ ] Delete dish: confirm → gone from admin and site (past orders keep their item name).
- [ ] Add group (title + columns like `S, L`) → new size columns appear in the dish table.
- [ ] Edit group columns → dish prices extend/truncate accordingly.
- [ ] Reorder groups / delete group (confirm mentions dishes).
- [ ] Supplements block: edit price (single or `100 / 150 / 200`), add supplement, rename, delete → customer supplement panel shows the new names/prices.
- [ ] **Ingredients labels** editor: edit a label (EN/FR/AR) → saved; rename a key → dishes using it show the new label; add a new label (`key` + EN/FR/AR); delete → confirm, dishes using it fall back gracefully.
- [ ] Reload after edits → everything persisted.

## F. Admin — settings tab

- [ ] Online ordering switch: turn **off** → customer site shows closed message + WhatsApp link, place-order button gone. Turn **on** → ordering works again.
- [ ] WhatsApp number: invalid value rejected with a message; valid → saved (normalised `213…`), customer WhatsApp link uses it.
- [ ] Currency changed → customer prices show the new currency, then set back to `DA`.
- [ ] Shop written address (EN/FR/AR), latitude, longitude, Google Maps link → saved and reflected in the customer “Find us / directions” block.
- [ ] Delivery zones: edit name/fee → customer delivery fee + zone list update; hide a zone → gone from checkout; add a zone → appears; delete → confirm → gone.
- [ ] Arabic view of settings is RTL and labels align properly.

## F2. Android apps (optional)

### Admin app

- [ ] On an Android phone, open <https://qrrestodz.github.io/smile-food-/admin-app/SmileFoodAdmin.apk>
      (or tap “📲 Get the Android app (APK)” on the admin login page) → the APK downloads.
- [ ] Tapping the file offers to install it (after allowing “Install unknown apps” once).
- [ ] App icon = smiling chef hat on deep red (v2.2.0); opens straight to the admin login (no address bar).
- [ ] In-app update (v2.2.0+): temporarily set `admin-app/version.json` `versionCode` higher than the installed app (e.g. `99`) and deploy, or test after a real release → opening the app shows **Update available** with your version and the notes, **Update now** opens the APK download in the browser, **Later** closes it and the app keeps working. With the matching `versionCode` no dialog appears; offline no error appears. Restore/redeploy the real `version.json` afterwards.
- [ ] Branded prompts (v2.4.0+): the **Update available** card and the *Allow notifications* / *Keep order alerts running* dialogs show the Smile Food design (rounded cream card, deep-red header with the restaurant logo, gold primary button, outlined secondary buttons); status messages slide in as rounded coloured bars at the bottom instead of plain grey toasts.
- [ ] Log in → dashboard loads; orders arrive and the chime plays.
- [ ] (New version 2.0.1) Re-download the APK and install it over the old app, open it once,
      and tap **Allow** for notifications → toast “Order alerts are on…”; a permanent
      “Order alerts are on — watching for new orders” notification appears in the status bar.
      If notifications were denied earlier, a dialog offers **Open settings**.
- [ ] Notifications (v2.3.1+) show the restaurant logo: the status bar shows the white chef-hat
      smiley silhouette and the notification shade shows the full-colour red restaurant logo on
      the order alert and on the ongoing “Smile Food Admin” notification.
- [ ] A *“Keep order alerts running”* dialog appears → **Allow background** → allow the system
      prompt (on Xiaomi/Huawei/Oppo/Vivo also tap **Autostart** and enable Smile Food Admin) →
      toast “Background alerts enabled…” and a test alert plays the notification sound.
- [ ] Right after opening v2.0.1 a one-time **“Order alerts are working”** test alert plays the
      phone's normal notification sound and vibrates. To re-test anytime: expand the ongoing
      notification → **Test sound**, or tap **Test alert** in the dashboard header.
- [ ] Supabase → SQL Editor → run `supabase/order-push.sql` once (creates the `watch_orders`
      function and removes the old Realtime trigger). The permanent notification must NOT say
      “Order alerts need setup…”.
- [ ] Background alert test: with the admin app **swiped away from recent apps** (closed), place a
      test order from the customer site → within ~3 seconds the phone plays the notification
      sound, vibrates and shows “New order #SF-…” with the total and Delivery/Pickup; tapping it
      opens the admin app.
- [ ] Orders list: default order is newest on top, oldest at the bottom. Sort by “Oldest first”
      reverses it; “By region” groups orders by delivery zone (newest first inside each zone,
      pickup last). Type chips filter All / Delivery / Pickup and combine with Active / Pending /
      History / All and the search box; the choices are remembered after reload.
- [ ] Reboot the phone (without opening the app) → place a test order → the notification still
      arrives (BootReceiver restarts the watcher).
- [ ] Print on an order → Android print dialog opens (printer or Save as PDF).
- [ ] WhatsApp button opens WhatsApp with the customer chat; the map link opens Maps.
- [ ] Turn on airplane mode → the app shows “No internet connection” + **Try again**; turning
      data back on and tapping Try again reloads the dashboard.
- [ ] Back button goes back inside the page / exits cleanly.
- [ ] Announcements tab (v2.3.0+): open **Announcements**, tap **Use my location** → Android asks
      to allow location → after allowing, the latitude/longitude fields fill with the current
      position. **Restaurant location** fills the coordinates saved in Settings.
- [ ] Share an announcement → it appears in **Sent messages** as *Announcement / Active*; in
      Google Sheets/Supabase `customer_messages` has the row. Share an area message (1 km²) →
      list shows *Area / Active* and `1 km² · radius ≈ 564 m`; **Map** opens the center.

### Customer app

- [ ] Welcome page shows a "Get our Android app" card as the last card of the welcome list, below
      "Call us" (EN / FR / AR texts).
- [ ] Opening <https://qrrestodz.github.io/smile-food-/customer-app/SmileFood.apk> (or tapping the
      card) downloads `SmileFood.apk`; it installs after allowing “Install unknown apps” once.
- [ ] App icon (v1.2.0) = bold smiling chef hat in cream & gold on deep red, clearly readable on the home screen (also the site tab favicon / iPhone Add to Home Screen icon).
- [ ] In-app update (v1.2.0+): temporarily set `customer-app/version.json` `versionCode` higher than the installed app (e.g. `99`) and deploy, or test after a real release → opening the app shows **Update available** with your version and the notes, **Update now** opens the APK download in the browser, **Later** closes it and the app keeps working. With the matching `versionCode` no dialog appears; offline no error appears. Restore/redeploy the real `version.json` afterwards.
- [ ] App opens the live site full-screen (welcome page, no address bar, no browser UI); the
      “Get our Android app” card is **not** shown inside the app.
- [ ] Menu, cart, checkout → Place order works; the confirmation shows the order number.
- [ ] Call buttons open the phone dialer; WhatsApp opens WhatsApp; Google Maps opens Maps.
- [ ] Airplane mode → “No internet connection” + **Try again** works after re-enabling data.
- [ ] Back button navigates inside the site / exits cleanly.
- [ ] Announcements & area offers (v1.3.0+): first launch shows **Stay updated with Smile Food**
      → **Allow** → Android asks for notifications (Allow) and location (Allow / precise or
      approximate) → a welcome notification *“Notifications are on — announcements and nearby
      offers…”* appears and a quiet ongoing *“Smile Food — Announcements & nearby offers are
      on”* stays in the status bar.
- [ ] Announcement, area-offer, welcome and ongoing notifications (v1.3.1+) show the restaurant
      logo: the white chef-hat smiley silhouette in the status bar and the full-colour red
      restaurant logo in the notification shade.
- [ ] Branded prompts (v1.4.0+): the **Stay updated**, **Turn on alerts**, **Keep alerts running** and **Update available** cards show the Smile Food design (rounded cream card, deep-red header with the restaurant logo, gold primary button, outlined secondary buttons); status messages slide in as rounded coloured bars above the call bar.
- [ ] Alerts history (v1.4.0+): the welcome header and the menu header show a bell button **Alerts / Alertes / التنبيهات** inside the app (hidden in desktop browsers); tapping it opens the Notifications screen in the site's current language (EN / FR / AR, right-to-left in Arabic); with nothing received yet it shows the “No notifications yet” card and a Back button.
- [ ] Share an announcement → when it notifies, swipe it away from the notification bar → open the bell → the message is still listed (kind chip “Announcement”, time). An area offer appears as “Nearby offer”.
- [ ] In the admin dashboard **Stop** (or **Delete**) that message → within ~10 seconds it disappears from the history screen and any copy still in the notification bar is removed; **Resume** (after Stop) → it notifies again. Messages still active when updating from v1.3.x appear in the history.
- [ ] If the battery dialog appears → **Allow background** → allow the system prompt (Xiaomi /
      Huawei / Oppo / Vivo: also **Autostart**) → returning shows *“Background alerts are on…”*.
- [ ] With the customer app **swiped away**, tap **Share** on an announcement in the admin
      dashboard → within ~10 seconds the customer phone rings/vibrates and shows the
      notification with the title and message; tapping it opens the app. It notifies only once
      (no repeat on later checks / app reopen).
- [ ] Area message: set the center to the phone's current location (or nearby) with area `1`
      km² and tap **Share in this area** → if the phone is already inside the circle it notifies
      within seconds; otherwise move into the circle (or set the center on the phone's position)
      → it notifies once on entering. Customers outside the circle get nothing.
- [ ] **Stop** a message in the admin list → nobody new is notified and within ~10 seconds it
      vanishes from customers' Alerts history and notification bar; **Resume** → it sends again.
      **Delete** removes it from the list, the feed and the customers' history.
- [ ] Deny notifications → no alert appears; next day (or next launch) the app offers **Open
      settings**. Deny location only → announcements still arrive, area offers do not.
- [ ] Reboot the phone → an active announcement shared afterwards still notifies (the boot
      receiver restarts the watcher).

## G. Mobile / tablet (phone in portrait)

- [ ] Customer site: sticky header nav, category chips, cart button, sheets usable with the thumb.
- [ ] Admin: tabs stay reachable, cards stack in one column, no zoom-out/horizontal scroll on Orders, Menu, Settings and all modals.
- [ ] Print on a phone or tablet works via the browser print dialog.

## H. Before handing out the link

- [ ] `supabase/schema.sql` (+ `order-safety.sql`, `order-push.sql`, `customer-messages.sql` for existing projects) + `seed.sql` ran without errors on the real Supabase project.
- [ ] Admin user created, **Auto Confirm** done, and added to `public.admins`.
- [ ] “Allow new users to sign up” turned **off** in Supabase Auth.
- [ ] `config.js` has the **Project URL** + **anon / publishable key** (never `service_role`).
- [ ] `/admin/` URL has a trailing slash and loads the login card.
- [ ] One real test order placed from a phone (mobile data, not Wi-Fi) and received + approved in the admin.
- [ ] Menu prices checked against the printed menu.
- [ ] Delivery fees + zones checked.
- [ ] WhatsApp number checked (click the WhatsApp link from a phone).
- [ ] Shop address / map pin checked.

---

### Known limitations (by design)

- Payment is **cash on delivery** only (no online payment gateway).
- New-order alerts rely on the dashboard tab staying open (polling every ~4 s); it is not a push
  notification when the browser is fully closed.
- Tracking requires the **private tracking code** given at checkout (no customer accounts/passwords).
- Admin is a single shared login (one or more users can be added to `public.admins` if needed).
- The menu has no product photos beyond emoji labels.
- Supabase free tier pauses a project after ~1 week with no activity; opening the Supabase
  dashboard resumes it.
