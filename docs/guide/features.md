# What Diaberry shows you, in detail

[Back to the README](../../README.md)

The README shows each screen in a few lines. This page is the careful version: what every part of Diaberry says, and what it deliberately does not.

## The screens

| | |
|---|---|
| **Diary** | Every day as a cell: time in range, a coloured bar, the tags you put on it. Tap a day to read it hour by hour. |
| **Patterns** | How the period compares with the one before, what stands out and the days behind it, what you are testing, your day in four parts, your week, what your tags explain, and an hour-by-hour percentile chart. |
| **Therapy** | The settings your loop runs on, written down by hand, and a timeline of every change you have made to them. |
| **Appointments** | A list of what you want to ask, and an archive of past visits with the numbers frozen as you brought them. |
| **Reports** | A clinic summary or your full record, printed straight from the browser. The print stylesheet *is* the PDF. |
| **Your data, your door** | Your loop uploads to Diaberry directly, or Diaberry reads the Nightscout you already have. Followers (a partner's phone, a wall display, a watch) get their own address and password and see what your loop sent. Nothing leaves your server unless you hand someone a link. |

Glucose is stored in mg/dL and displayed in whichever unit you read. Every
screen works on a phone; it installs as a PWA.

## Patterns

**Patterns tries to be worth opening.** The card at the top says whether the
period went better, worse or much the same than the one before it, in one word
and three numbers. Under it are up to three things that stand out: one about
your lows, one about your highs, and one that is useful or good news. Anything
else it found waits behind *See more*. The one about your lows says what came
before them when it can (exercise, a preset, a big bolus, a lower evening) and
when they were if it cannot. If you log carbs, the one about your highs also
says when that part of the day has the meal that raises you most. High nights
have a pattern of their own when they mostly follow a big bolus you gave after 8
pm. A preset is named only when you go low with it on much more often than at
the same time of day without it. No pattern about lows counts a quick dip: under
fifteen minutes and never under 3.0 mmol/L (54 mg/dL). Nearly every one of them
opens: the days it was counted from, each with that day's trace and the moment
that mattered marked on it, and often a grey line with the days it *doesn't*
describe or the numbers behind it. Nothing is a score and nothing grades you. A
rule says the moment, the count, and the one thing in front of it that you could
change. When it cannot find such a thing it says how often the pattern did not
happen, or nothing more, instead of inventing a cause. Ignore one and only that
goes quiet: ignore your mornings and it can still tell you about your
afternoons, from the next day.

**Time machine** is at the bottom of Patterns: every month you have, as far back
as your diary goes, drawn as a snail with one turn a year and coloured by time in
range, lows, insulin or carbs. A colour compares a month with your own other
months, not with a target, and there is no verdict. Press a month for its days.
On a phone it is a box above the number boxes, which opens it full screen.
The period at the top of the page does not change it.

## Experiments

Under those you can start an **experiment**: one deliberate change, a part of the
day, and a fixed number of days. When the run ends Diaberry compares it against
the same number of days before it started and answers, and it will tell you
that two weeks could not tell your change from an ordinary swing, because so
few nights usually cannot. A verdict says the two percentages, how much of
the spread lay on each side of zero, and what run length would settle it. It is
not a p-value and it is not advice; it is arithmetic you can check, and the days
are all still there to look at.

## Carbohydrates

If you log carbohydrates, Diaberry counts them: grams a day in the right rail,
and a chart of insulin and carbs still on board beside your day. It turns itself
on when it sees carbs in your last two weeks, and Profile → Carbohydrates
settles it either way for good.

## Your loop's own numbers

The on-board numbers are your loop's own: the figures Trio, AAPS, iAPS or Loop
uploaded to Nightscout and dosed on at the time, not something Diaberry works
out for itself. So they are the numbers your pump app showed you, including the
ones below zero: an hour where your loop held insulin back reads as a debt, and
where it was switched off or your phone was out of range the line simply stops
rather than pretending. If you inject rather than loop, there is nothing to
draw, and the chart is not there at all.

They describe a day you have already had, and they are not a dose. Your pump or
loop is the only thing that knows what is in you now.

## What your loop changed, on the day

Under the day's glucose plot sits a thin row of dashed pills: every time you
told your loop to behave differently (a temporary target, an override or a
preset, a profile switch), spanning the hours it was running. Hover one and it
says what it was and what it changed. It needs nothing from you: your loop
already uploads these, and this is what turns a flat afternoon from a
coincidence into something you did.

## Therapy

The Therapy tab is your loop app's own settings tree (Trio's, Loop's or
AndroidAPS's), laid out and spelled the way the phone in your hand spells it,
and you keep it by hand. Diaberry cannot read your phone, and it never fills the
sheet in from anything your loop uploads. **Nothing on this page syncs, in
either direction, ever.** What the sheet is for is the timeline under it: tap a
row, change the value, say why in one line, save. Months later, when two weeks
went unusually well, that timeline is what tells you what you changed before it.
The tab appears once Diaberry knows which app you run; in Sidecar mode, where it
only reads a Nightscout and never learns what is behind it, there is no tab.
