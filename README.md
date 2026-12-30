# autotouch.el

[![CI](https://github.com/Autotouch-AI/autotouch.el/actions/workflows/ci.yml/badge.svg)](https://github.com/Autotouch-AI/autotouch.el/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Official Emacs Lisp client for [Autotouch AI](https://www.autotouch.ai).

Autotouch is the outbound harness that puts account research, buying signals, verified emails and mobile numbers, multichannel sequences, a parallel dialer (up to 6 lines at once), and a unified inbox in one workspace—so both AI agents and reps work from the full context, whether you automate outreach or keep rep approval in the loop.

- **Zero external dependencies** — built on Emacs 28.1+ built-in `url` and `json`.
- **Interactive commands** — `M-x autotouch-check-auth`, `M-x autotouch-search-leads`, and `M-x autotouch-search-companies`.
- **Full REST API coverage** — auth checks, leads CRUD, scalar lead updates, contact channels, companies CRUD, search queries, and canonical bulk deletes.
- **MELPA quality checks in CI** — verified with strict `byte-compile`, `checkdoc`, `package-lint`, and ERT unit tests.

## Installation

### Manual / `use-package` (Emacs 29+ `:vc`)

```elisp
(use-package autotouch
  :vc (:url "https://github.com/Autotouch-AI/autotouch.el" :rev :newest)
  :custom
  (autotouch-api-key (getenv "AUTOTOUCH_API_KEY")))
```

## Authentication

Generate a scoped Developer API Key in [Autotouch](https://app.autotouch.ai) (**Settings -> Developer API Keys**). See the [Autotouch REST API documentation](https://www.autotouch.ai/docs/api) for required scopes (`leads:read`, `leads:write`, `companies:read`, `companies:write`).

```bash
export AUTOTOUCH_API_KEY="your-api-key"
```

## Usage

### Interactive Commands

- `M-x autotouch-check-auth` — verify your API key and inspect granted scopes.
- `M-x autotouch-search-leads` — search leads and view results in `*Autotouch*`.
- `M-x autotouch-search-companies` — search companies and view results in `*Autotouch*`.

### Programmatic API

```elisp
(require 'autotouch)

(autotouch-auth-check)

(autotouch-create-lead
 '((email . "alex@acme.com")
   (first_name . "Alex")
   (last_name . "Rivera")
   (title . "VP of Sales")))

(autotouch-query-leads "Alex" 25 nil t)

(autotouch-create-company
 '((name . "Acme Corp")
   (domain . "acme.com")
   (employee_count . 250)))
```

## Links

- Website: [https://www.autotouch.ai](https://www.autotouch.ai)
- API Docs: [https://www.autotouch.ai/docs/api](https://www.autotouch.ai/docs/api)
- OpenAPI Spec: [https://github.com/Autotouch-AI/autotouch-openapi](https://github.com/Autotouch-AI/autotouch-openapi)

## License

MIT — see [LICENSE](LICENSE).
