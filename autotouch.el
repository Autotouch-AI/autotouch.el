;;; autotouch.el --- Client for the Autotouch AI REST API  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Autotouch AI

;; Author: Autotouch AI <support@autotouch.ai>
;; Assisted-by: Antigravity:gemini
;; Maintainer: Autotouch AI <support@autotouch.ai>
;; Version: 0.1.0
;; Package-Requires: ((emacs "28.1"))
;; Keywords: comm, tools
;; URL: https://www.autotouch.ai

;; Permission is hereby granted, free of charge, to any person obtaining a copy
;; of this software and associated documentation files (the "Software"), to deal
;; in the Software without restriction, including without limitation the rights
;; to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
;; copies of the Software, and to permit persons to whom the Software is
;; furnished to do so, subject to the following conditions:
;;
;; The above copyright notice and this permission notice shall be included in
;; all copies or substantial portions of the Software.
;;
;; THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
;; IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
;; FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
;; AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
;; LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
;; OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
;; SOFTWARE.

;;; Commentary:

;; Official Emacs Lisp client for the Autotouch AI REST API
;; (<https://www.autotouch.ai>).  Built solely on Emacs's built-in `url' and
;; `json' libraries with zero external dependencies.
;;
;; Set `autotouch-api-key' or export the `AUTOTOUCH_API_KEY' environment
;; variable, then run interactive commands such as `autotouch-check-auth',
;; `autotouch-search-leads', or `autotouch-search-companies', or call the
;; programmatic functions directly from Emacs Lisp.

;;; Code:

(require 'json)
(require 'subr-x)
(require 'url)
(require 'url-http)
(require 'url-util)

(defvar url-http-end-of-headers)
(defvar url-http-response-status)

(defgroup autotouch nil
  "Client for the Autotouch AI REST API."
  :group 'tools
  :prefix "autotouch-"
  :link '(url-link :tag "Homepage" "https://www.autotouch.ai")
  :link '(url-link :tag "API Docs" "https://www.autotouch.ai/docs/api"))

(defcustom autotouch-api-key nil
  "Developer API key for authenticating with Autotouch AI.
When nil, fall back to the `AUTOTOUCH_API_KEY' environment variable."
  :type '(choice (const :tag "Use AUTOTOUCH_API_KEY env var" nil)
                 (string :tag "API key"))
  :group 'autotouch)

(defcustom autotouch-base-url "https://app.autotouch.ai/api"
  "Base URL for the Autotouch AI REST API.
Overridden by the `AUTOTOUCH_BASE_URL' environment variable when non-empty."
  :type 'string
  :group 'autotouch)

(defcustom autotouch-timeout 30
  "HTTP request timeout in seconds."
  :type 'integer
  :group 'autotouch)

(defconst autotouch-version "0.1.0"
  "Version string of the `autotouch' package.")

(defconst autotouch-user-agent (concat "autotouch-el/" autotouch-version)
  "User-Agent header sent with Autotouch API requests.")

(defconst autotouch--lead-contact-channel-keys
  '("email" "email_addresses" "phone" "phone_number"
    "primary_phone" "phone_numbers")
  "Contact channel keys excluded from scalar lead update payloads.")

(define-error 'autotouch-error "Autotouch API error")
(define-error 'autotouch-config-error "Autotouch configuration error"
              'autotouch-error)

(defvar autotouch-request-function #'autotouch--url-request
  "Function used to execute HTTP requests.
Called with (METHOD URL HEADERS BODY) and expected to return a plist
with `:status' (integer) and `:body' (string).  Bind this in tests to
mock HTTP responses.")

(defun autotouch--resolve-api-key ()
  "Return the configured API key or signal `autotouch-config-error'."
  (let* ((raw (or autotouch-api-key (getenv "AUTOTOUCH_API_KEY") ""))
         (key (string-trim raw)))
    (when (string-empty-p key)
      (signal 'autotouch-config-error
              '("Missing API key; set `autotouch-api-key' or AUTOTOUCH_API_KEY")))
    key))

(defun autotouch--resolve-base-url ()
  "Return the normalized Autotouch API base URL."
  (let* ((env-url (getenv "AUTOTOUCH_BASE_URL"))
         (raw (if (and env-url (not (string-empty-p (string-trim env-url))))
                  env-url
                autotouch-base-url))
         (clean (string-trim-right (string-trim raw) "/+")))
    (when (string-empty-p clean)
      (signal 'autotouch-config-error '("Base URL must not be empty")))
    clean))

(defun autotouch--require-id (value name)
  "Validate that identifier VALUE for NAME is a non-empty string."
  (unless (stringp value)
    (error "Autotouch: %s must be a string" name))
  (let ((clean (string-trim value)))
    (when (string-empty-p clean)
      (error "Autotouch: %s must not be empty" name))
    clean))

(defun autotouch--normalize-ids (ids name)
  "Return trimmed non-empty strings from IDS or signal an error for NAME."
  (let ((clean (delq nil
                     (mapcar (lambda (item)
                               (when (stringp item)
                                 (let ((trimmed (string-trim item)))
                                   (unless (string-empty-p trimmed)
                                     trimmed))))
                             ids))))
    (unless clean
      (error "Autotouch: %s must contain at least one non-empty ID" name))
    clean))

(defun autotouch--url-request (method url headers body)
  "Send an HTTP request using `url-retrieve-synchronously'.
METHOD is an uppercase HTTP verb string, URL is the full request URL,
HEADERS is an alist of header pairs, and BODY is a UTF-8 JSON string or
nil."
  (let* ((url-request-method method)
         (url-request-extra-headers headers)
         (url-request-data (when body (encode-coding-string body 'utf-8)))
         (buf (url-retrieve-synchronously url t t autotouch-timeout)))
    (unless buf
      (signal 'autotouch-error (list 0 "No response from Autotouch API" "")))
    (unwind-protect
        (with-current-buffer buf
          (let ((status (or url-http-response-status 0))
                (resp-body
                 (if (and (boundp 'url-http-end-of-headers)
                          url-http-end-of-headers)
                     (decode-coding-string
                      (buffer-substring-no-properties
                       (1+ url-http-end-of-headers)
                       (point-max))
                      'utf-8)
                   "")))
            (list :status status :body resp-body)))
      (when (buffer-live-p buf)
        (kill-buffer buf)))))

(defun autotouch--parse-json (text)
  "Parse JSON TEXT into a Lisp object using alists, or return nil."
  (when (and (stringp text) (not (string-empty-p (string-trim text))))
    (condition-case nil
        (json-parse-string text
                           :object-type 'alist
                           :array-type 'list
                           :null-object nil
                           :false-object :false)
      (json-error nil))))

(defun autotouch--extract-error-message (parsed raw status)
  "Extract a human-readable error message from PARSED, RAW, and STATUS."
  (or (and (listp parsed)
           (let ((val (or (alist-get 'detail parsed)
                          (alist-get 'message parsed)
                          (alist-get 'error parsed))))
             (cond
              ((and (stringp val) (not (string-empty-p (string-trim val))))
               val)
              (val (format "%s" val))
              (t nil))))
      (and (stringp raw)
           (not (string-empty-p (string-trim raw)))
           (string-trim raw))
      (format "Autotouch API request failed with HTTP %d" status)))

(defun autotouch--alist-key-string (key)
  "Convert alist KEY (symbol or string) to a string."
  (cond
   ((symbolp key) (symbol-name key))
   ((stringp key) key)
   (t (format "%s" key))))

(defun autotouch--encode-alist (alist)
  "Encode ALIST as a JSON object string."
  (let ((table (make-hash-table :test #'equal)))
    (dolist (pair alist)
      (puthash (autotouch--alist-key-string (car pair))
               (cdr pair)
               table))
    (json-serialize table :null-object nil :false-object :false)))

(defun autotouch--coerce-company-payload (payload omit-domain)
  "Return a normalized company alist from PAYLOAD.
When OMIT-DOMAIN is non-nil, drop the immutable `domain' field.  Numeric
`employee_count' values are coerced to strings."
  (unless (listp payload)
    (error "Autotouch: company payload must be an alist"))
  (let (result)
    (dolist (pair payload)
      (let ((k (autotouch--alist-key-string (car pair)))
            (v (cdr pair)))
        (unless (and omit-domain (string= k "domain"))
          (when (and (string= k "employee_count") (numberp v))
            (setq v (number-to-string v)))
          (push (cons k v) result))))
    (nreverse result)))

(defun autotouch-request (method path &optional body)
  "Send an authenticated JSON request with HTTP METHOD to PATH.
Optional BODY is an alist serialized to JSON.  Return the parsed JSON
response as an alist, or signal `autotouch-error' on non-2xx responses."
  (let* ((api-key (autotouch--resolve-api-key))
         (base-url (autotouch--resolve-base-url))
         (norm-path (if (string-prefix-p "/" path) path (concat "/" path)))
         (url (concat base-url norm-path))
         (encoded-body (when body
                         (if (stringp body)
                             body
                           (autotouch--encode-alist body))))
         (headers `(("Authorization" . ,(concat "Bearer " api-key))
                    ("Accept" . "application/json")
                    ("User-Agent" . ,autotouch-user-agent)
                    ,@(when encoded-body
                        '(("Content-Type" . "application/json")))))
         (resp (funcall autotouch-request-function
                        (upcase method) url headers encoded-body))
         (status (plist-get resp :status))
         (raw-body (or (plist-get resp :body) ""))
         (parsed (autotouch--parse-json raw-body)))
    (when (or (< status 200) (>= status 300))
      (signal 'autotouch-error
              (list status
                    (autotouch--extract-error-message parsed raw-body status)
                    raw-body)))
    parsed))

;;;###autoload
(defun autotouch-auth-check ()
  "Verify the configured Developer API Key via `GET /auth/check'."
  (autotouch-request "GET" "/auth/check"))

(defun autotouch-create-lead (payload)
  "Create a new lead via `POST /leads/' from alist PAYLOAD."
  (unless (listp payload)
    (error "Autotouch: lead payload must be an alist"))
  (autotouch-request "POST" "/leads/" payload))

(defun autotouch-get-lead (lead-id)
  "Retrieve a lead by LEAD-ID via `GET /leads/{id}'."
  (let ((id (autotouch--require-id lead-id "lead-id")))
    (autotouch-request "GET" (concat "/leads/" (url-hexify-string id)))))

(defun autotouch-update-lead (lead-id payload)
  "Update scalar profile fields on LEAD-ID via `PUT /leads/{id}'.
PAYLOAD is an alist.  Contact channel keys and nested lists or vectors
are omitted; use `autotouch-add-lead-contact-channels' to merge emails
or phone numbers."
  (let ((id (autotouch--require-id lead-id "lead-id"))
        filtered)
    (unless (listp payload)
      (error "Autotouch: lead update payload must be an alist"))
    (dolist (pair payload)
      (let ((k (autotouch--alist-key-string (car pair)))
            (v (cdr pair)))
        (unless (or (member k autotouch--lead-contact-channel-keys)
                    (and (listp v) (not (null v)))
                    (vectorp v)
                    (hash-table-p v))
          (push (cons k v) filtered))))
    (autotouch-request "PUT"
                       (concat "/leads/" (url-hexify-string id))
                       (nreverse filtered))))

(defun autotouch-add-lead-contact-channels (lead-id &optional emails phones)
  "Merge EMAILS and PHONES onto LEAD-ID via `POST /leads/{id}/contact-channels'."
  (let* ((id (autotouch--require-id lead-id "lead-id"))
         (clean-emails (delq nil
                             (mapcar (lambda (s)
                                       (when (stringp s)
                                         (let ((tr (string-trim s)))
                                           (unless (string-empty-p tr) tr))))
                                     emails)))
         (clean-phones (delq nil
                             (mapcar (lambda (s)
                                       (when (stringp s)
                                         (let ((tr (string-trim s)))
                                           (unless (string-empty-p tr) tr))))
                                     phones)))
         body)
    (when (and (null clean-emails) (null clean-phones))
      (error "Autotouch: provide at least one non-empty email or phone"))
    (when clean-emails
      (push (cons "emails" (vconcat clean-emails)) body))
    (when clean-phones
      (push (cons "phones" (vconcat clean-phones)) body))
    (autotouch-request
     "POST"
     (concat "/leads/" (url-hexify-string id) "/contact-channels")
     (nreverse body))))

(defun autotouch-query-leads (&optional search limit cursor include-count)
  "Search and paginate leads via `POST /leads/query'.
SEARCH is an optional query string, LIMIT defaults to 25, CURSOR is an
optional pagination token, and INCLUDE-COUNT requests total counts when
non-nil."
  (let ((lim (or limit 25)))
    (when (< lim 1)
      (error "Autotouch: limit must be at least 1"))
    (let ((pagination (make-hash-table :test #'equal))
          (body (make-hash-table :test #'equal)))
      (puthash "limit" lim pagination)
      (when (and (stringp cursor) (not (string-empty-p (string-trim cursor))))
        (puthash "cursor" (string-trim cursor) pagination))
      (puthash "pagination" pagination body)
      (when (and (stringp search) (not (string-empty-p (string-trim search))))
        (puthash "search" (string-trim search) body))
      (when include-count
        (puthash "include_count" t body))
      (autotouch-request "POST" "/leads/query"
                         (json-serialize body :null-object nil :false-object :false)))))

(defun autotouch-delete-leads (lead-ids)
  "Delete leads in LEAD-IDS via `POST /leads/delete'."
  (let* ((ids (autotouch--normalize-ids lead-ids "lead-ids"))
         (selection (make-hash-table :test #'equal))
         (body (make-hash-table :test #'equal)))
    (puthash "mode" "ids" selection)
    (puthash "ids" (vconcat ids) selection)
    (puthash "selection" selection body)
    (autotouch-request "POST" "/leads/delete"
                       (json-serialize body :null-object nil :false-object :false))))

(defun autotouch-create-company (payload)
  "Create a company via `POST /companies/' from alist PAYLOAD.
Numeric `employee_count' values are coerced to strings."
  (autotouch-request "POST" "/companies/"
                     (autotouch--coerce-company-payload payload nil)))

(defun autotouch-get-company (company-id)
  "Retrieve a company by COMPANY-ID via `GET /companies/{id}'."
  (let ((id (autotouch--require-id company-id "company-id")))
    (autotouch-request "GET" (concat "/companies/" (url-hexify-string id)))))

(defun autotouch-update-company (company-id payload)
  "Update mutable fields on COMPANY-ID via `PATCH /companies/{id}'.
PAYLOAD is an alist.  Omits `domain' and coerces `employee_count' to a
string."
  (let ((id (autotouch--require-id company-id "company-id")))
    (autotouch-request "PATCH"
                       (concat "/companies/" (url-hexify-string id))
                       (autotouch--coerce-company-payload payload t))))

(defun autotouch-query-companies (&optional search qualified-only limit cursor)
  "Search and paginate companies via `POST /companies/query'.
SEARCH is an optional query string, QUALIFIED-ONLY filters to qualified
companies when non-nil, LIMIT defaults to 25, and CURSOR is an optional
pagination token."
  (let ((lim (or limit 25)))
    (when (< lim 1)
      (error "Autotouch: limit must be at least 1"))
    (let ((body (make-hash-table :test #'equal)))
      (puthash "qualified_only" (if qualified-only t :false) body)
      (puthash "limit" lim body)
      (when (and (stringp search) (not (string-empty-p (string-trim search))))
        (puthash "search" (string-trim search) body))
      (when (and (stringp cursor) (not (string-empty-p (string-trim cursor))))
        (puthash "cursor" (string-trim cursor) body))
      (autotouch-request "POST" "/companies/query"
                         (json-serialize body :null-object nil :false-object :false)))))

(defun autotouch-delete-companies (company-ids)
  "Delete companies in COMPANY-IDS via `POST /companies/delete'."
  (let* ((ids (autotouch--normalize-ids company-ids "company-ids"))
         (selection (make-hash-table :test #'equal))
         (body (make-hash-table :test #'equal)))
    (puthash "mode" "ids" selection)
    (puthash "ids" (vconcat ids) selection)
    (puthash "selection" selection body)
    (autotouch-request "POST" "/companies/delete"
                       (json-serialize body :null-object nil :false-object :false))))

(defun autotouch-primary-email (lead)
  "Return the primary email address from LEAD alist, or nil if absent."
  (when (listp lead)
    (let ((direct (alist-get 'email lead)))
      (if (and (stringp direct) (not (string-empty-p (string-trim direct))))
          (string-trim direct)
        (let ((addresses (alist-get 'email_addresses lead))
              first
              primary)
          (dolist (entry addresses)
            (let ((addr (cond
                         ((stringp entry) (string-trim entry))
                         ((listp entry)
                          (let ((a (or (alist-get 'address entry)
                                       (alist-get 'email entry))))
                            (when (stringp a) (string-trim a))))
                         (t nil)))
                  (is-primary (and (listp entry)
                                   (or (eq (alist-get 'is_primary entry) t)
                                       (eq (alist-get 'primary entry) t)))))
              (when (and addr (not (string-empty-p addr)))
                (when (and is-primary (null primary))
                  (setq primary addr))
                (unless first
                  (setq first addr)))))
          (or primary first))))))

(define-derived-mode autotouch-view-mode special-mode "Autotouch"
  "Major mode for viewing Autotouch AI API responses.")

(defun autotouch--display-result (title data)
  "Display DATA under TITLE in the `*Autotouch*' buffer."
  (let ((buf (get-buffer-create "*Autotouch*")))
    (with-current-buffer buf
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (format "%s\n%s\n\n" title (make-string (length title) ?=)))
        (pp data buf)
        (goto-char (point-min)))
      (autotouch-view-mode))
    (display-buffer buf)))

;;;###autoload
(defun autotouch-check-auth ()
  "Verify the Autotouch API key and display the response."
  (interactive)
  (let ((result (autotouch-auth-check)))
    (autotouch--display-result "Autotouch Auth Check" result)))

;;;###autoload
(defun autotouch-search-leads (query)
  "Search Autotouch leads matching QUERY and display results."
  (interactive "sSearch Autotouch leads: ")
  (let ((result (autotouch-query-leads query 25 nil t)))
    (autotouch--display-result (format "Autotouch Leads: %s" query) result)))

;;;###autoload
(defun autotouch-search-companies (query)
  "Search Autotouch companies matching QUERY and display results."
  (interactive "sSearch Autotouch companies: ")
  (let ((result (autotouch-query-companies query nil 25 nil)))
    (autotouch--display-result (format "Autotouch Companies: %s" query) result)))

(provide 'autotouch)
;;; autotouch.el ends here
