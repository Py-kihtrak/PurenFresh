# Riders: set up and test

Riders sign in at `/rider` with phone + PIN. Each sees only their own stops, only for today, and never any payment.
Each bag has a QR code (`/o/<code>`). A rider who scans it sees the stop and any warning. Anyone else sees only
the status, a masked name and the flat, and needs the last 4 digits of the ordering phone to see the bill.

Test on the `dev` preview first (`https://dev.purenfresh.pages.dev`). It uses the same real database, so use a test
order on a test date and cancel it afterwards.

## A. Database (Supabase SQL Editor)
- [ ] Run `sql/10_riders.sql`. Then run `sql/07_sheet_sync.sql` again (it now sends Delivered, Rider and Issue).
      Both are safe to re-run. 10 must come first: 07 reads its new columns.
- [ ] Run block D of `sql/05_checks.sql`: still all `false`.
- [ ] Run block E: exactly the 26 names listed above it. No `sync_` name may appear.

## B. Sheet
- [ ] Extensions > Apps Script: replace `Code.gs` with `Code.feedback.gs` and `Routes` with `Routes.gs`. Save.
- [ ] Reload the Sheet. Veg Admin > Setup > **1. Setup / upgrade sheets**. This adds the Riders tab and the
      DeliveredAt, Rider and Issue columns on Orders.
- [ ] Riders tab: add a test rider (your own second phone): Name, Phone (10 digits), Active `Y`.
- [ ] Veg Admin > **Publish prices**. The message ends "Riders active: 1".
- [ ] Veg Admin > **Give a rider a temporary PIN**: enter the rider's phone. Send the PIN with the WhatsApp link.

## C. Rider sign-in
- [ ] On the rider's phone open `/rider`. Sign in with the phone and the temporary PIN.
      It must ask for a new PIN. Two different PINs are refused; the same PIN twice is saved.
- [ ] Wrong PIN: "Wrong PIN. 4 tries left." After 5 wrong tries the rider is locked until a new temporary PIN.
- [ ] With no route sent yet the page says "No stops for you today".

## D. A day's run (use a test date: place 3 test orders for it from the shop, one of them unpaid)
- [ ] Veg Admin > **Build buy list + packing slips** for the test date. The unpaid order is in the NOT PAID box
      at the top of BuyList and not in Packing. Tick it, run again: it is now in Packing and the tick is kept.
- [ ] Veg Admin > **Plan delivery routes**. The Vehicle column shows the rider's name. Two orders in one building
      get their own numbers, next to each other (for example 4 and 5).
- [ ] Type 2 in the Bags column for one order.
- [ ] Veg Admin > **Send to riders (stops)**. Packing is now in rider + stop order, with Rider, Stop, Bags and
      QR link at the end. The old Labels and RiderMessages tabs are removed; the WhatsApp backup messages are at
      the bottom of the Routes tab.
- [ ] Veg Admin > **Print labels (50 x 75 mm)** > Open labels to print. A new tab opens with one sticker per bag
      ("Bag 1 of 2", "Bag 2 of 2") and the print window. Choose **Save as PDF** (paper 50 x 75 mm, margins None,
      scale 100%) and check the PDF: big stop number, rider, date, first name, flat, item count, QR, no payment.
      An order with no map pin says "NO PIN, Call customer". If nothing opens, allow pop-ups for the Sheet.
- [ ] Scan one printed or on-screen QR with a phone camera: it opens `www.purenfresh.co.in/o/<code>`.
- [ ] Riders see only **today's** stops. For a test date that is not today, change the delivery date of one
      test order to today in Supabase (Table Editor > orders > delivery_date), or run the test on the day.
- [ ] On the rider's phone tap refresh: the stops appear in order with "0 of 3 done".
- [ ] Navigate opens Google Maps with two-wheeler directions to that stop. Call dials the receiver.
- [ ] **Delivered**: the next stop shows, the progress bar moves. Within 5 minutes the Sheet's Orders tab shows
      Status Delivered, DeliveredAt and the rider's name.
- [ ] **Undo** under Done: the stop comes back. After 10 minutes the Undo button is gone.
- [ ] **Report issue > Not home**: the stop moves to the end of the list. **Refused** or **Other** (Other needs a
      note): the stop moves to Done, and the Orders tab shows it in Issue.
- [ ] Turn on flight mode and tap Delivered: a red "No signal" bar with Retry. Turn it off, tap Retry: it saves.

## E. Scanning (scan a label, or open the QR link from the Packing tab)
- [ ] As the rider, the next stop's bag: "Right bag".
- [ ] As the rider, a later stop's bag: "Not your next stop" (Deliver still works).
- [ ] As the rider, a cancelled order's bag: "Cancelled". An order of another rider: "Not on your route" with
      their name. An order for another day: "Not for today".
- [ ] In a private window (nobody signed in): only the status, a masked name and the flat. Wrong last 4 digits:
      "That does not match". After 5 tries in an hour: "Too many tries". Right digits: items and bill, never the
      address or phone.
- [ ] Signed in on the shop as the customer who placed it: the items and bill show without the digits.
- [ ] `https://dev.purenfresh.pages.dev/o/TEST1234` shows "Not found" (the rewrite works). The same on `www`
      after merging to `main`.

## F. Re-plan and switch off
- [ ] After Send to riders, run Plan delivery routes again for the same date: the message starts
      "Stops changed. Run Send to riders again and reprint labels." Print labels now refuses until you send again.
- [ ] Riders tab: set the test rider's Active to `N`, Publish prices. The rider's page asks them to sign in again,
      and sign-in says the number is not on the riders list.
- [ ] Cancel the test orders, and clear their rows in the Sheet with Clear contents.

## Good to know
- Riders count "x of y done" over every stop: delivered, cancelled and issues other than Not home are done.
- A rider sign-in lasts 30 days from the last use. Deactivating a rider signs them out at once.
- Orders that are moved by hand in the Vehicle column need "Re-plan after moving orders" before Send to riders.
- If Packing is rebuilt after planning (a tick added or removed), Send to riders asks you to plan again.
