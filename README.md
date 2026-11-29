# HomeEye

HomeEye watches over a home: its network, servers, storage, media and smart-home systems, on one private page that
runs on a computer in the home.

## Install

On the Linux computer that will run HomeEye (Ubuntu, Debian, Raspberry Pi OS, Rocky, Alma or RHEL; 4 GB of memory or
more), open a terminal and run:

```bash
curl -fsSL https://gethomeeye.github.io/homeeye/install.sh | bash
```

It asks for the email and password you will use to sign in to HomeEye (a download token only if HomeEye's
downloads refuse this computer).

Everything else is automatic. The installer installs or upgrades Docker, downloads HomeEye and sets it up for this
computer's address and network. It then creates your account and starts HomeEye.

If you have a license key, save it as `license.key` in the folder you run the command from. Otherwise HomeEye asks
for it on the page.

When it finishes, open the address it shows (`https://` and the computer's IP address) and sign in. Your browser warns
about the certificate the first time, because HomeEye made its own; choose Advanced and continue. HomeEye then scans
your network and shows the systems it found, ready to add.

## Update

Run the same command again. It keeps every setting and asks nothing.

## Forgot your password?

On the computer that runs HomeEye, run:

```bash
curl -fsSL https://gethomeeye.github.io/homeeye/install.sh | bash -s -- --reset-password
```

It asks for the account's email and a new password. Anyone signed in to HomeEye can change settings; anyone else can
only look.

## Remove HomeEye

```bash
curl -fsSL https://gethomeeye.github.io/homeeye/install.sh | bash -s -- --remove
```

## What the installer does

[`install.sh`](install.sh) is short. Read it before running it if you like. It:

1. Installs Docker with Docker's own installer if it is missing.
2. Downloads HomeEye from Docker Hub (signing in with a token only if the downloads are refused).
3. Runs the full installer from the HomeEye release image, which installs into `/opt/homeeye`.

The install log is saved in `/opt/homeeye/install.log`.
