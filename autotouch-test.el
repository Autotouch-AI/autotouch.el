;;; autotouch-test.el --- Tests for autotouch.el  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Autotouch AI

;;; Commentary:

;; ERT unit tests for `autotouch'.

;;; Code:

(require 'cl-lib)
(require 'ert)
(require 'autotouch)

(defmacro autotouch-test--with-mock (status body-str captured &rest forms)
  "Run FORMS with a mocked HTTP transport returning STATUS and BODY-STR.
Each outgoing request plist is pushed onto CAPTURED."
  (declare (indent 3))
  `(let* ((autotouch-api-key "at_test_key")
          (autotouch-base-url "https://app.autotouch.ai/api/")
          (autotouch-request-function
           (lambda (method url headers body)
             (push (list :method method :url url :headers headers :body body)
                   ,captured)
             (list :status ,status :body ,body-str))))
     ,@forms))

(ert-deftest autotouch-test-missing-api-key ()
  "Signal `autotouch-config-error' when no API key is configured."
  (let ((autotouch-api-key nil)
        (process-environment (cons "AUTOTOUCH_API_KEY=" process-environment)))
    (should-error (autotouch-auth-check) :type 'autotouch-config-error)))

(ert-deftest autotouch-test-auth-check ()
  "Verify `autotouch-auth-check' sends Bearer auth and parses JSON."
  (let (captured)
    (autotouch-test--with-mock 200 "{\"authenticated\":true}" captured
      (let ((res (autotouch-auth-check)))
        (should (eq (alist-get 'authenticated res) t))
        (let ((req (car captured)))
          (should (equal (plist-get req :method) "GET"))
          (should (equal (plist-get req :url)
                         "https://app.autotouch.ai/api/auth/check"))
          (should (equal (cdr (assoc "Authorization" (plist-get req :headers)))
                         "Bearer at_test_key"))
          (should (equal (cdr (assoc "User-Agent" (plist-get req :headers)))
                         autotouch-user-agent)))))))

(ert-deftest autotouch-test-leads-lifecycle ()
  "Verify lead CRUD, scalar update filtering, channels, query, and delete."
  (let (captured)
    (autotouch-test--with-mock 200 "{\"id\":\"lead_1\"}" captured
      (autotouch-create-lead '((email . "alex@acme.com") (first_name . "Alex")))
      (should (equal (plist-get (car captured) :method) "POST"))
      (should (equal (plist-get (car captured) :url)
                     "https://app.autotouch.ai/api/leads/"))

      (autotouch-get-lead "lead/1")
      (should (equal (plist-get (car captured) :url)
                     "https://app.autotouch.ai/api/leads/lead%2F1"))

      (autotouch-update-lead
       "lead_1"
       '((title . "VP Sales")
         (email . "ignored@acme.com")
         (phone . "+1555")
         (nested . ((a . 1)))))
      (let ((parsed (json-parse-string (plist-get (car captured) :body)
                                       :object-type 'alist)))
        (should (equal (plist-get (car captured) :method) "PUT"))
        (should (equal parsed '((title . "VP Sales")))))

      (autotouch-add-lead-contact-channels "lead_1" '("alex@acme.com" " ") '("+15551234567"))
      (should (equal (plist-get (car captured) :url)
                     "https://app.autotouch.ai/api/leads/lead_1/contact-channels"))

      (autotouch-query-leads "Alex" 10 "cur_1" t)
      (should (equal (plist-get (car captured) :url)
                     "https://app.autotouch.ai/api/leads/query"))
      (let ((q (json-parse-string (plist-get (car captured) :body)
                                  :object-type 'alist)))
        (should (equal (alist-get 'search q) "Alex"))
        (should (equal (alist-get 'limit (alist-get 'pagination q)) 10)))

      (autotouch-delete-leads '("lead_1" " " "lead_2"))
      (let ((d (json-parse-string (plist-get (car captured) :body)
                                  :object-type 'alist)))
        (should (equal (alist-get 'mode (alist-get 'selection d)) "ids"))))))

(ert-deftest autotouch-test-companies-lifecycle ()
  "Verify company create, update coercion/domain omission, query, and delete."
  (let (captured)
    (autotouch-test--with-mock 200 "{\"id\":\"comp_1\"}" captured
      (autotouch-create-company '((name . "Acme") (domain . "acme.com") (employee_count . 250)))
      (let ((c (json-parse-string (plist-get (car captured) :body) :object-type 'alist)))
        (should (equal (alist-get 'employee_count c) "250")))

      (autotouch-update-company "comp_1" '((name . "Acme Inc") (domain . "new.com") (employee_count . 500)))
      (let ((u (json-parse-string (plist-get (car captured) :body) :object-type 'alist)))
        (should (equal (plist-get (car captured) :method) "PATCH"))
        (should-not (alist-get 'domain u))
        (should (equal (alist-get 'employee_count u) "500")))

      (autotouch-query-companies "Acme" t 20)
      (should (equal (plist-get (car captured) :url)
                     "https://app.autotouch.ai/api/companies/query"))

      (autotouch-delete-companies '("comp_1"))
      (should (equal (plist-get (car captured) :url)
                     "https://app.autotouch.ai/api/companies/delete")))))

(ert-deftest autotouch-test-error-and-primary-email ()
  "Verify API error signaling and primary email extraction."
  (let (captured)
    (autotouch-test--with-mock 401 "{\"detail\":\"Invalid API key\"}" captured
      (let ((err (should-error (autotouch-auth-check) :type 'autotouch-error)))
        (should (equal (nth 1 err) 401))
        (should (equal (nth 2 err) "Invalid API key")))))
  (should (equal (autotouch-primary-email '((email . "direct@acme.com")))
                 "direct@acme.com"))
  (should (equal (autotouch-primary-email
                  '((email_addresses . (((address . "a@acme.com") (is_primary . :false))
                                        ((address . "b@acme.com") (is_primary . t))))))
                 "b@acme.com")))

(ert-deftest autotouch-test-interactive-commands ()
  "Verify interactive commands populate the `*Autotouch*' buffer."
  (let (captured)
    (autotouch-test--with-mock 200 "{\"authenticated\":true}" captured
      (cl-letf (((symbol-function 'display-buffer) #'ignore))
        (autotouch-check-auth))
      (with-current-buffer "*Autotouch*"
        (should (eq major-mode 'autotouch-view-mode))
        (should (string-match-p "Autotouch Auth Check" (buffer-string)))))))

(provide 'autotouch-test)
;;; autotouch-test.el ends here
