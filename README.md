<div align="center">

# LUMEEGY

**A framework-free e-commerce engine for the Egyptian market, built in plain PHP and MySQL.**

![PHP](https://img.shields.io/badge/PHP-8.1%2B-777BB4?logo=php&logoColor=white)
![MySQL](https://img.shields.io/badge/MySQL-8.0-4479A1?logo=mysql&logoColor=white)
![Apache](https://img.shields.io/badge/Apache-2.4-D22128?logo=apache&logoColor=white)
![JavaScript](https://img.shields.io/badge/JavaScript-vanilla-F7DF1E?logo=javascript&logoColor=black)
![Dependencies](https://img.shields.io/badge/framework-none-success)
![Security](https://img.shields.io/badge/security%20tests-16%2F16%20passed-brightgreen)

</div>

---

## Overview

LUMEEGY is a complete online store: a fast storefront, a full admin panel and
local payment methods, with no framework and no Composer. Every page is a plain
PHP file served directly by Apache.

The project was then put through a full security assessment: threat modelling,
static and dynamic scanning, manual penetration testing, and new security
controls that were verified before and after.

## Features

**Storefront**
- Catalogue with categories, product variants and live search
- Cart, checkout and order tracking
- Customer accounts with Google sign-in and password reset
- Contact form and newsletter sign-up

**Payments**
- Paymob (card) with a verified HMAC webhook
- InstaPay (manual transfer with receipt upload)
- Cash on delivery

**Admin panel**
- Orders, products, variants, categories and shipping zones
- Media library (images and video) and a drag-and-drop page builder
- Themes, settings, users and roles
- Analytics, visit insights, abandoned checkouts and an activity log
- Security Events dashboard

**Integrations**
- Meta Pixel and Conversions API
- Transactional email through PHPMailer or Resend

## Tech stack

| Layer | Technology |
|---|---|
| Back end | PHP 8.1+ (procedural) |
| Database | MySQL 8 through PDO, prepared statements only |
| Web server | Apache 2.4 with `mod_rewrite`, `mod_headers` and `.htaccess` |
| Front end | Server-rendered HTML, vanilla JavaScript, CSS |
| Hosting | Hostinger (repository root is the web root) |

## Getting started

1. Clone the repository and copy `.env.example` to `.env`. Fill in the `DB_*` values and `SITE_URL`.
2. Create the database from `database/schema.sql`.
3. Serve the repository root with Apache, with `mod_rewrite` enabled.
4. Set `ENV=development` locally to see errors. Keep `ENV=production` everywhere else.
5. Set up payments and the email sender in **Admin → Settings**.

On Windows, `run.ps1` starts and checks MySQL and Apache in order:

```powershell
.\run.ps1 -Check     # preflight only
.\run.ps1            # start the database, then the web server, then open the site
```

## Project structure

```text
/                 storefront pages (each file is a public URL)
admin/            admin panel and admin JSON APIs
api/              storefront JSON endpoints and the payment webhook
includes/         shared code: core functions, mail, payments, security log
config/           .env loading and the database connection
assets/           CSS, JavaScript and uploaded media
database/         schema, migrations and a local test seed
docs/security/    security assessment, test cases, reports and evidence
```

`includes/`, `config/` and `database/` are blocked from the web.

## Security

| Area | Control |
|---|---|
| Injection | Prepared statements everywhere; dynamic sorting from a whitelist |
| XSS | Output escaping and a Content-Security-Policy on every response |
| CSRF | Per-session tokens on every form and AJAX request |
| Access control | Role checks on admin pages and APIs; ownership checks on orders |
| Authentication | Strong password policy, progressive delay, account lockout with admin unlock |
| Sessions | Strict mode, HttpOnly and SameSite cookies, Secure on HTTPS |
| Uploads | Type read from file content, random names, size limits, no script execution |
| Errors and monitoring | Generic error pages with a reference ID; security events logged to a dashboard |
| Headers | HSTS and a full set of security headers, error pages included |

**Assessment.** STRIDE threat model → SAST with Semgrep (custom rule set) and
code review → DAST with OWASP ZAP → manual testing with Burp Suite, sqlmap and
curl, following OWASP WSTG and scored with CVSS 3.1. All 16 security test cases
pass. The full report and evidence are in [docs/security/](docs/security/README.md).

## Contributing

- Branches `<type>/<topic>` from `main`, Conventional Commits, merge commits only.
- Run `php -l` on every changed PHP file before committing.
- Code rules (prepared statements, escaped output, CSRF, order helpers) are in [CLAUDE.md](CLAUDE.md).
- Secrets live in `.env`, which is never committed.

---

<div align="center">
<sub>Built for the Security in Software Engineering course · AASTMT</sub>
</div>
