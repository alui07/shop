---
name: Pell & Marsh
description: A quiet, practical home goods storefront on a white ground.
colors:
  background: "#ffffff"
  foreground: "#1b1f23"
  primary: "#1b1f23"
  primary-foreground: "#ffffff"
  muted: "#f1f3f4"
  muted-foreground: "#5a6268"
  border: "#e3e6e8"
  input: "#7f878d"
  destructive: "#b3261e"
  success: "#1e6b3a"
  success-surface: "#e6f4ea"
  warning: "#8a5300"
  warning-surface: "#fdf1db"
typography:
  display:
    fontFamily: "Figtree, Figtree Fallback, ui-sans-serif, system-ui, sans-serif"
    fontSize: "clamp(2.5rem, 4vw, 3.375rem)"
    fontWeight: 650
    lineHeight: 1.08
    letterSpacing: "-0.02em"
  headline:
    fontFamily: "Figtree, Figtree Fallback, ui-sans-serif, system-ui, sans-serif"
    fontSize: "1.75rem"
    fontWeight: 650
    lineHeight: 1.25
  title:
    fontFamily: "Figtree, Figtree Fallback, ui-sans-serif, system-ui, sans-serif"
    fontSize: "1.375rem"
    fontWeight: 600
    lineHeight: 1.35
  body:
    fontFamily: "Figtree, Figtree Fallback, ui-sans-serif, system-ui, sans-serif"
    fontSize: "1rem"
    fontWeight: 400
    lineHeight: 1.5
  label:
    fontFamily: "Figtree, Figtree Fallback, ui-sans-serif, system-ui, sans-serif"
    fontSize: "0.875rem"
    fontWeight: 500
    lineHeight: 1.43
rounded:
  md: "8px"
  lg: "10px"
  xl: "14px"
  full: "9999px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "16px"
  panel: "20px"
  lg: "24px"
  xl: "32px"
components:
  button-primary:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.primary-foreground}"
    typography: "{typography.label}"
    rounded: "{rounded.md}"
    padding: "8px 16px"
    height: "36px"
  button-main-action:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.primary-foreground}"
    rounded: "{rounded.md}"
    height: "48px"
    width: "100%"
  button-outline:
    backgroundColor: "{colors.background}"
    textColor: "{colors.foreground}"
    rounded: "{rounded.md}"
  header-search:
    backgroundColor: "{colors.muted}"
    textColor: "{colors.foreground}"
    rounded: "{rounded.full}"
    height: "44px"
  badge-neutral:
    backgroundColor: "{colors.muted}"
    textColor: "{colors.foreground}"
    rounded: "{rounded.md}"
    padding: "2px 8px"
  badge-success:
    backgroundColor: "{colors.success-surface}"
    textColor: "{colors.success}"
  badge-warning:
    backgroundColor: "{colors.warning-surface}"
    textColor: "{colors.warning}"
  summary-panel:
    backgroundColor: "{colors.muted}"
    rounded: "{rounded.xl}"
    padding: "20px"
---

# Design System: Pell & Marsh

The tokens live in `apps/web/src/index.css`, the components in `apps/web/src/components`. If this file and the code disagree, the code is right.

## Overview

**Creative North Star: "The Usual, Played Straight"**

A store that works the way shoppers expect: white ground, near-black ink, one photo banner and a neat product grid. Product pictures supply the color; the interface around them stays quiet. The store does not explain that it is a demo, with one deliberate exception: the footer says so.

Admin and status pages share the colors and type in a narrower layout. The fake payment page is the one deliberate exception (see Components). There is a light theme only.

**Key Characteristics:**

- White ground, ink text, ink primary buttons
- Color outside the pictures only for success, warning and error
- One typeface, Figtree
- Hairline-separated lists instead of bordered cards
- Short, sparse motion

## Colors

Ink and cool grays on white, with three status colors.

### Primary

- **Ink** (`foreground`, `primary`, `ring`): text, primary buttons, the current page, focus outlines and the banner's text panel.

### Neutral

- **White** (`background`): the page, outline buttons, and alerts inside the summary panel.
- **Quiet Surface** (`muted`; `secondary` and `accent` have the same value): the summary panel, header search, picture placeholders, neutral badges and hover fills.
- **Slate** (`muted-foreground`): secondary text such as categories, unit prices, dates and result counts.
- **Hairline** (`border`): dividers and outline button edges.
- **Field Edge** (`input`): borders of inputs and selects.

### Status

- **Error Red** (`destructive`): alert borders and error text.
- **Success Green** (`success` on `success-surface`): the "Paid" badge. The green alone colors "Added to cart".
- **Warning Amber** (`warning` on `warning-surface`): the "Awaiting payment" and "Refund pending" badges, the reservation notice and the fake payment notice.

### Contrast

The target is WCAG 2.2 AA: at least 4.5:1 for text, and 3:1 for large text and the edges that identify a control.

| Pair                                | Ratio           |
| ----------------------------------- | --------------- |
| Ink on white / Quiet Surface        | 16.6:1 / 14.9:1 |
| Slate on white / Quiet Surface      | 6.2:1 / 5.6:1   |
| Error Red on white                  | 6.5:1           |
| Success Green on its tint           | 5.7:1           |
| Warning Amber on its tint           | 5.7:1           |
| Field Edge on white / Quiet Surface | 3.7:1 / 3.3:1   |
| Hairline on white                   | 1.3:1           |

### Named Rules

**The Status Color Rule.** Red, green and amber only report a state, and words always say the same thing.

**The Hairline Rule.** Hairline is too faint to identify a control. Use Field Edge for inputs and selects; an outline button relies on its text label.

## Typography

**Font:** Figtree, one variable file with weights 300 to 900. A local Arial, Liberation Sans or Arimo with adjusted metrics stands in while it loads, so text does not move when it arrives. The Content Security Policy allows fonts from the site's own origin only. The file is served from `apps/web/src/assets/fonts`, next to its source and licence. It holds the Latin subset; other scripts use the system fallback.

### Hierarchy

- **Display** (650, 40 to 54px, line height 1.08): the banner sentence only, 28px on phones.
- **Headline** (650, 28px, 1.25): the page `h1` on shopper pages; admin, status and error pages use 600. The wordmark is the same size at weight 700.
- **Title** (600, 22px, 1.35): totals and the product page price. Product names in the grid are 18px, then 22px from 640px, at weight 500.
- **Body** (400, 16px, 1.5): default text. Product descriptions stop at 65 characters a line.
- **Label** (500, 14px, 1.43): field labels, badges and standard buttons. The same size at weight 400 carries dates, unit prices and other secondary text.

### Named Rules

**The Steady Numbers Rule.** Prices, totals and counts use tabular figures. Amounts in cart, checkout and order lines never wrap inside a number.

## Layout

- **Container:** shopper pages are up to 90rem wide, with side padding of 16px, 32px from 640px and 64px from 1024px (`apps/web/src/lib/layout.ts`). Admin and status pages stop at 72rem.
- **Product grid:** 2 columns, 3 from 768px, 4 from 1024px.
- **Product page:** picture and details side by side (3 to 2) from 768px, stacked below.
- **Cart, checkout and order:** lines plus a 22rem summary panel from 1024px, where the panel is sticky. Below that they stack: the panel follows the lines in cart and checkout, and comes before them on an order, so paying needs no long scroll.
- **Orders:** a single list, up to 48rem wide.
- **Header:** wordmark, search and account links, then a row of categories. On phones the cart or sign-in link sits beside the wordmark and search takes its own row. The category row scrolls sideways and fades at an edge that has more.

Long names and searches wrap anywhere, so pages do not scroll sideways at 320px.

## Elevation & Depth

Flat. Depth comes from the Quiet Surface against white. Nothing floats, and the summary panel has neither border nor shadow. The only shadow is a faint control edge (`0 1px 2px 0 rgb(0 0 0 / 0.05)`) on inputs, selects and outline buttons.

## Shapes

- **8px** (`md`): buttons, fields, badges, alerts.
- **10px** (`lg`): product pictures and placeholders.
- **14px** (`xl`): the banner and the summary panel.
- **Full** (`full`): the header search and its button, and the active and inactive labels in the admin table.

Pictures are 4:3 and cropped to fill, with a 1px inner outline of 10% black so pale photos keep an edge on white. Icons are inline SVG line drawings.

## Components

### Buttons

- **Primary:** ink fill, white text, 36px high; 90% ink on hover.
- **Main action:** the same button at 48px, full width, 16px text. Used for Add to cart, Checkout, Place order and Pay now.
- **Outline:** white with a hairline edge, Quiet Surface on hover. Used for Remove, Cancel order and Sign out.
- **States:** pressing scales to 0.97. Focus shows a 3px ring of 50% ink. Disabled and busy buttons drop to 50% opacity.

When Checkout or Place order is unavailable, a sentence in the panel says why, and the button refers to it with `aria-describedby`.

### Other components

- **Fields:** White fields with a Field Edge border and 8px corners. Labels sit above, or beside the select in the catalog toolbar from 640px. Focus darkens the border and adds the 3px ring. Invalid admin fields get a red border and a message below. The header search is a 44px Quiet Surface pill with a visually hidden label.
- **Demo bar:** While a demo runs, a full-width Quiet Surface strip with a hairline below sits under the header: "Demo: 24 minutes left" in tabular figures. The time is not a live region. When the demo has ended, the same strip says "Your demo has ended" (a status message) with a primary "Start a new demo" button. It takes focus when a change removes the focused control.
- **Try the demo:** Replaces the sign-in link or button and keeps its style. While starting it uses `aria-disabled`, so it keeps focus. A refusal appears as small alert text by the button.
- **Email preview:** Below a paid order in a demo, after a hairline: the heading "Preview of the email we send", From, To and Subject as a term list, then the body as plain text with its line breaks. It never says the mail was sent.
- **Footer:** A hairline, then in Slate "Pell & Marsh is a portfolio demo. It takes no real orders or payments." and a Status link. It shows in every stack, on every page except the fake payment page.
- **Navigation:** Text links. The current category has a 2px ink underline, heavier weight and `aria-current`; current account links are heavier. A "Skip to content" link appears on focus.
- **Product card:** Picture, name, category, price; no border, fill or add-to-cart button. The whole card is one link, the name underlines on hover, and focus outlines the card.
- **Pictures:** WebP files in `apps/web/src/assets`, served from the site's own origin. The Content Security Policy blocks other hosts and `data:` URIs, so `assetsInlineLimit: 0` in `vite.config.ts` stops Vite from inlining small files. Product pictures come at 400 and 800px. Alt text is empty where the product name is beside the picture, and the name on the product page. A product without a picture shows a line icon on the Quiet Surface.
- **Line item:** One product in a cart, checkout or order: a thumbnail (72px, 96px from 640px), the name and details, then the amounts, with a hairline below. The amounts move to a right-hand column when the line itself is wide enough.
- **Summary panel:** The filled block that holds the total and the main action. Messages about that action appear inside it, above the button. While an order awaits payment, an amber "Reserved until" notice comes first.
- **Status badge:** A short status on a tint: amber for awaiting payment and refund pending, green for paid, neutral for cancelled, expired and refunded. Screen readers hear "Status:" first.
- **Alerts and empty states:** A page or form error is ink text in a red-bordered 8px box with `role="alert"`. Add-to-cart and sign-out errors are plain text, and a failed sign-in is red text. An empty cart or order list is one sentence and a "Browse products" link.
- **Motion:** CSS only. Buttons take 150ms to press. "Added to cart" and a rising cart count fade in and move 4px over 200ms. These use `cubic-bezier(0.23, 1, 0.32, 1)`. With reduced motion only the fade remains.

### Fake payment page

`/fake-psp/$token` deliberately leaves the store's look, so nobody mistakes it for a real payment provider or for the store itself:

- no store header, footer or name
- the system font instead of Figtree
- square corners on its notice, alerts and buttons
- a dashed amber notice, "Test page: no real payment is taken", before the heading
- one narrow column (28rem) with no logo, padlock or card fields

It keeps the same color tokens, text sizes and focus styles, so the contrast rules still hold.

## Do's and Don'ts

### Do:

- **Do** use the tokens in `index.css`, and check new color pairs against the ratios above.
- **Do** give each page one main action, 48px high and full width in its panel or column.
- **Do** keep a visible focus style on every control.
- **Do** serve new fonts and pictures from `apps/web/src/assets`, and record their source and licence there.

### Don't:

- **Don't** load fonts, pictures, styles or scripts from another origin, or use `data:` URIs or inline styles. The built site's Content Security Policy blocks them; the Vite dev server does not, so the problem only shows in the built image.
- **Don't** use color alone to show a status or the current page.
- **Don't** put text directly on a photo; the banner text sits on a solid ink panel.
- **Don't** bring the store's name, font or rounded corners to the fake payment page, or the dashed notice to the store.
- **Don't** show delivery, review, discount or stock-count claims. The shopper API has no data for them.
