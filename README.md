<div align="center">

# LUMEEGY

**A security-hardened e-commerce engine for the Egyptian market, built in plain PHP and MySQL.**

![PHP](https://img.shields.io/badge/PHP-8.1%2B-777BB4?logo=php&logoColor=white)
![MySQL](https://img.shields.io/badge/MySQL-8.0-4479A1?logo=mysql&logoColor=white)
![Apache](https://img.shields.io/badge/Apache-2.4-D22128?logo=apache&logoColor=white)
![OWASP](https://img.shields.io/badge/OWASP-WSTG%20%7C%20Top%2010-000000?logo=owasp&logoColor=white)
![Security tests](https://img.shields.io/badge/security%20tests-16%2F16%20passed-brightgreen)
![High/Critical](https://img.shields.io/badge/high%20%2F%20critical%20findings-0-brightgreen)

</div>

---

## Overview

LUMEEGY is a complete online store, with a storefront, an admin panel and local
payment methods, written without a framework or Composer. Its main focus is
**security**: the codebase went through threat modelling, static and dynamic
scanning, and manual penetration testing. New security controls were then built
and checked again with the same tests.

| Result | |
|---|---|
| Security test cases | **16 / 16 passed** across 8 categories |
| Findings at baseline | 15 (0 Critical, 0 High, 6 Medium, 7 Low, 2 Info) |
| Findings left after hardening | 4 low-impact residual or accepted risks, all documented |
| New controls | 4 security controls, 3 hardening changes, 3 static-analysis fixes |

## Security hardening

### Methodology

```text
STRIDE threat model  →  SAST (Semgrep + code review)  →  DAST (OWASP ZAP)
        →  manual testing (Burp Suite, sqlmap, curl)  →  fix  →  re-test
```

- **Standards:** OWASP WSTG for test design, OWASP Top 10 (2021) and CWE for
  classification, CVSS 3.1 for severity.
- **Threat model:** 21 STRIDE threats across 6 trust boundaries, ranked by
  likelihood and impact to decide what gets tested first.
- **Positive controls:** every attack is paired with the same action done by an
  authorised user, so a blocked result proves the control worked and the page
  isn't simply broken.
- **Scope:** all testing ran against a local copy with seeded test data. The
  live site was never scanned.

### Security tools

| Tool | Layer | Used for |
|---|---|---|
| **Semgrep** | SAST | Source scan with a custom 12-rule set plus `p/php`, `p/owasp-top-ten` and `p/xss`; run before and after the fixes |
| **OWASP ZAP** | DAST | Authenticated spider, AJAX spider and active scan; header and cookie checks |
| **Burp Suite** | Manual | Intruder (brute force), Proxy (upload tampering), Repeater (request replay) |
| **sqlmap** | Manual | Automated SQL-injection probing of search and product parameters |
| **curl** | Manual | Scripted, repeatable attack requests and header checks |
| **Playwright / DevTools** | Evidence | Browser automation for screenshots and the live demo runner |

### Security controls added

| ID | Control | What it does |
|---|---|---|
| **C1** | Security logging and monitoring | `security_events` table and an admin **Security Events** dashboard. Logs failed logins, lockouts, CSRF rejections, access denials and rejected uploads. Log entries are length-capped, cleaned of control characters and stripped of secrets |
| **C2** | Password policy | 10–128 characters, mixed case and a digit (or a 16+ character passphrase), checked against a 2,659-entry common-password list, and rejects passwords that contain the user's email or name. Enforced on the server |
| **C3** | Secure error handling | Global exception, error and fatal-error handlers. Users see a generic page with a reference ID, and full details go only to the server log. Custom 403, 404 and 500 pages |
| **C4** | Account lockout | Throttling per email and IP address, a growing delay after each failed attempt, a lockout message showing the time left, and an admin **Unlock** button. Login errors are worded the same for real and unknown accounts, so attackers can't use them to tell which emails exist |
| **H1** | HTTP security headers | CSP with `frame-ancestors`, HSTS over HTTPS, nosniff, X-Frame-Options; headers on error responses too; `X-Powered-By` removed; integrity checks (SRI) on third-party scripts |
| **H2** | Session hardening | `use_strict_mode`, cookie-only sessions, HttpOnly, `SameSite=Strict` for admin and `Lax` for the storefront, Secure on HTTPS, a new session ID at login |
| **H3** | Upload hardening | One shared validator: real file type detected from its contents, script extensions blocked anywhere in the file name, embedded `<?php` and scripts rejected, SVG cleaned, 8 MB size limit, random file names, no script execution in `assets/` |

### Security areas and mitigations

| Area | Threat | Mitigation | Verified by |
|---|---|---|---|
| **SQL injection** | Data theft through search, filters and IDs | Prepared statements only; `ORDER BY` from a whitelist | Burp, sqlmap ("not injectable") |
| **Cross-site scripting** | Session theft through reflected or stored scripts | Output escaping with `h()`; Content-Security-Policy | Reflected and stored payloads |
| **CSRF** | Forged actions by a logged-in user | Per-session tokens on every form and AJAX call; SameSite cookies | Cross-origin attacker page |
| **Authentication** | Brute force, weak passwords, discovering which emails exist | C2 password policy, C4 lockout and delay, identical error messages | Burp Intruder, raw POSTs |
| **Authorization / IDOR** | Customer reaching admin pages or other customers' orders | Role checks on every admin page and API; `can_view_order()` ownership check | Guest, customer and admin role tests |
| **Session management** | Session fixation and hijacking | H2 strict mode, cookie flags, a new session ID at login | Forged and replayed session IDs |
| **File upload** | Web shell disguised as an image | H3 type detection from content, name rules, random names, `.htaccess` blocking scripts | `shell.php`, `shell.php.jpg`, PHP-in-JPEG |
| **Business logic** | Tampering with price, quantity or shipping zone | Server-side recalculation of totals; checks on stock, variant ownership and shipping zone | Tampered cart and checkout requests |
| **Payments** | Forged payment callback | Paymob webhook accepted only with a valid HMAC signature | Code review |
| **Information disclosure** | Stack traces, versions, exposed config | C3 error handling; version headers hidden; `includes/`, `config/` and `database/` blocked from the web | Error triggers, `curl -I` |
| **Logging and monitoring** | Attacks leaving no trace | C1 security event log and dashboard | Event counts checked after each test |
| **Transport and headers** | Downgrade attacks, clickjacking, tampered third-party scripts | H1 HSTS, CSP, frame protection, SRI | ZAP, `curl -I` |
| **Open redirect** | Phishing through post-login redirects | `safe_redirect_path()` | Code review |

### Accepted residual risks

- CSP still allows `'unsafe-inline'`. Removing it needs nonces, which are out of scope.
- The Google Fonts stylesheet has no SRI, because its content differs per browser.
- No `Cross-Origin-Embedder-Policy` header, because it would break the Paymob
  iframe and YouTube embeds.

The full assessment is in [docs/security/](docs/security/README.md): threat model,
test plan, 16 test cases with evidence, Semgrep, ZAP, Burp and sqlmap reports,
and the **Vulnerability Assessment Report** (PDF).

## Features

- **Storefront:** catalogue with variants and live search, cart, checkout, order tracking, customer accounts with Google sign-in
- **Payments:** Paymob (card), InstaPay (manual transfer), cash on delivery
- **Admin panel:** orders, products, variants, categories, shipping zones, media library, drag-and-drop page builder, themes, users and roles, analytics, activity log, Security Events dashboard
- **Integrations:** Meta Pixel and Conversions API, email through PHPMailer or Resend

## Tech stack

| Layer | Technology |
|---|---|
| Back end | PHP 8.1+ (procedural), no framework, no Composer |
| Database | MySQL 8 through PDO |
| Web server | Apache 2.4 with `mod_rewrite`, `mod_headers` and `.htaccess` |
| Front end | Server-rendered HTML, vanilla JavaScript, CSS, Chart.js |
| Hosting | Hostinger |

## Getting started

1. Copy `.env.example` to `.env` and fill in the `DB_*` values and `SITE_URL`.
2. Create the database from `database/schema.sql`.
3. Serve the repository root with Apache, with `mod_rewrite` and `mod_headers` enabled.
4. Use `ENV=development` locally and `ENV=production` everywhere else.
5. Set up payments and the email sender in **Admin → Settings**.

On Windows, `run.ps1` starts and checks MySQL and Apache in order (`.\run.ps1 -Check` runs the preflight only).
For a local security-test copy with seeded data, see [docs/security/local-setup.md](docs/security/local-setup.md).

## Project structure

```text
/                 storefront pages (each file is a public URL)
admin/            admin panel and admin JSON APIs
api/              storefront JSON endpoints and the payment webhook
includes/         core functions, payments, mail, security log, error handler
config/           .env loading and the database connection
assets/           CSS, JavaScript and uploaded media
database/         schema, migrations and the security-test seed
docs/security/    threat model, test cases, tool reports, evidence and the final report
```

## Contributing

- Branches `<type>/<topic>` from `main`, Conventional Commits, merge commits only.
- Run `php -l` on every changed PHP file before committing.
- Security rules for contributors (prepared statements, escaped output, CSRF, order helpers) are in [CLAUDE.md](CLAUDE.md).
- Secrets live in `.env`, which is never committed.
