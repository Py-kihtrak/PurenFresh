# Product

<!-- impeccable:product-schema 1 -->

## Platform

web app

## Users

Households in north-east Secunderabad/Hyderabad (Neredmet, Sainikpuri, Alwal, Malkajgiri, ECIL and nearby), ordering vegetables for the next day's cooking. A wide mix of ages and comfort with phones: older home cooks who may prefer Telugu and use basic Android phones, alongside working families ordering late in the evening. They use it on a mobile browser, usually at night before the cutoff.

## Product Purpose

Pure N Fresh lets a customer pick vegetables by evening and get them at the door the next morning. The shop buys at the mandi each morning against the night's orders. Success means a customer can place an order and pay in under a minute, trust the prices, and come back daily.

## Positioning

Mandi-fresh daily, at lower prices than quick-commerce apps. Produce is bought for that day's orders, not held as stock, and the next-morning model is what makes the prices possible. Quick-commerce apps (Zepto, Blinkit) compete on speed. This product competes on freshness and price.

## Operating Context

- Order window closes at a cutoff hour (currently 11 PM, set in the Sheet). Delivery is the next morning, and orders can be edited or skipped until the cutoff.
- Delivery areas are drawn zones (Inner, Outer, Extended), each with its own delivery fee, free-delivery threshold and minimum order.
- Payment is by any UPI app. Each payment gets an ID and a unique paise amount so the owner can match bank credits by hand. The customer taps "I've paid", and the owner marks it Paid in the Payments tab.
- A wallet holds top-ups, overpayments and credits, and is used before asking for UPI.
- The owner runs the day from a Google Sheet: buy list, packing slips, marking orders delivered. Help and changes happen on WhatsApp.

## Capabilities and Constraints

- A single static `index.html` hosted on Netlify. The backend is Google Apps Script (`Code.gs`) over a Google Sheet. There is no build step or framework.
- Login uses phone number + a 4-digit PIN. There are up to 5 saved addresses, each placed with a map pin (Leaflet).
- Items show Telugu and English names plus a transliteration. Search covers English, Telugu and Hindi names.
- Weight items are priced per 500 g, with % discounts at 1 kg and 2 kg.
- Responses from Apps Script take seconds (cold starts), so the app shows cached data first.
- Undecided: optimistic order placement and pre-reserved payment IDs are under discussion, not built.

## Brand Commitments

- Name: Pure N Fresh. Tagline: "Mandi-fresh vegetables at your door tomorrow morning".
- Voice: friendly and plain, like a trusted early-morning vegetable cart. Short and clear, never salesy.
- Telugu is a first-class language alongside English (the page is `lang="te"`).

## Evidence on Hand

- Product photos for about 60 items in `img/160/` and `img/320/`, a hero image (`img/hero.webp`, `img/hero-sm.webp`), app icons and a splash animation.
- FSSAI status is "Applied". Do not show it as licensed.
- The business is just launching. There are no testimonials, customer counts, ratings or press, and none may be invented.

## Product Principles

1. Ordering at night in under a minute. Every extra tap or wait costs a repeat customer.
2. Prices and totals the customer can trust: what they see is what they pay, including fees and wallet use.
3. Works for a 65-year-old on a basic Android phone in Telugu as well as for a busy professional.
4. Honest about the model: next-morning delivery and a cutoff, stated plainly and never hidden.
5. Easy for one owner to run from a spreadsheet, so the frontend never assumes more back-office than exists.

## Accessibility & Inclusion

Large, readable type and big tap targets for older users. Telugu text must render well (Noto Sans Telugu / Baloo Tammudu 2). The app must stay usable on low-end Android phones and slow mobile data.
