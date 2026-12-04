# Setting up and signing in

[Back to the README](../../README.md)

## Setting up

The wizard asks what runs your insulin first, because that decides whether
Diaberry can be any use to you at all: it reads what a looping app uploads, and
there is nothing for it to read if you inject with pens. From there it is a
handful of questions and a passkey, and it hands over to a screen that tells
you honestly what has and has not arrived yet, with a way in either way.

Do this part on a computer. Diaberry works well on your phone, but the wizard
is made for a keyboard, so a phone that opens your setup link is asked to use a
computer instead. The link is not used up by that; open the same one on the
computer. When you are done, Diaberry shows you how to put itself on your phone.
The only exception is a device that does not say it is a phone, such as an iPad
or a phone asking for the desktop site; those get the wizard as it is.

## The tour

Once setup is done, and only on a computer, a small card in the corner offers a
short tour, once. It plays on example data, not on your own numbers: a cursor
walks through the Diary, a single day, Patterns, Therapy, Appointments, Reports
and Sharing. It is a short walk-through to watch; you try things in your own
Diary afterwards. Nothing in it is saved or sent, and the only thing Diaberry
keeps is that the tour is over. Skip it any time; Profile → *Restart the tour*
brings it back.

The example is a set of saved copies of Diaberry's own screens, filled with
made-up days, so the tour needs no data of yours. Your own server hands the
screens over like files and the tour sends nothing back; every address and code
it shows is invented. A phone is never offered the tour, and neither is an
account made from a backup, because someone arriving with a file has used
Diaberry before.

If you choose pens, the wizard tells you plainly that pens are not supported and
are not planned, and stops there. It asks for nothing and links nowhere. Diaberry
is open code, so you are welcome to add pen support yourself.

## Getting in

Diaberry has **no passwords**. The only credential is a passkey, created during
setup and stored on your device.

**Register a second passkey.** Profile → My passkeys → Add a passkey. If your
passkeys sync (iCloud Keychain, Google Password Manager), the one you have is
already on your other devices, and a second is insurance against losing the
account they sync through. If they do not sync, it is the only way back in
short of a recovery link over SSH. Adding one takes two taps: the first asks
for a passkey you already have, to show it is you, and the button then says
*Now add the new passkey* for the second. Without that, anyone holding your
unlocked, signed-in laptop could add a passkey of their own, which would still
work after you signed the laptop out.

On a desktop browser Diaberry offers to put itself on your phone: a small card
in the bottom-left corner, and the same thing permanently in Profile. Scanning
its QR code opens nothing but this server's own address; nothing is sent
anywhere and the code is drawn on your own machine. The card asks three times
(a week apart, then a fortnight) and then never again on that browser. Both it
and the Profile section disappear once you have a second passkey, on the
reasoning that you have evidently already done it.

Removing a passkey signs out every other device at the same time, so if one is
lost or stolen, deleting its passkey really does cut it off. The device you are
holding stays signed in.

If every passkey is gone, run this on the server over SSH:

```sh
docker exec diaberry bin/rails diaberry:recovery
```

It prints a link that is good for fifteen minutes and **works exactly once**.
Opening it spends it, and running the task again cancels any older link still
sitting in your scrollback. It signs you in as you, so add a passkey straight
away: that device has half an hour to add one without a passkey to show, which
is the one time Diaberry does not ask (after that, run the task again). There is deliberately no way to do this from the web; the task needs SSH,
which is already total access to the machine, so it widens nothing.
