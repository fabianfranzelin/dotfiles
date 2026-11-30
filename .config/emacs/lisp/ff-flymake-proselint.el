;;; ff-flymake-proselint.el --- Flymake backend for proselint >= 0.16 -*- lexical-binding: t; -*-

;;; Commentary:
;; `flymake-collection-proselint' calls "proselint --json -", which
;; proselint 0.16 rejects: its command line became
;; "proselint check -o json" and the JSON layout changed.  This file
;; defines a replacement backend for the new interface.

;;; Code:

(require 'flymake)
(require 'flymake-collection)
(require 'flymake-collection-define)

(flymake-collection-define-enumerate ff/flymake-proselint
  "Flymake checker using Proselint (version 0.16 or newer).

See URL `https://github.com/amperser/proselint'."
  :title "proselint"
  :pre-let ((proselint-exec (executable-find "proselint")))
  :pre-check (unless proselint-exec
               (error "Cannot find proselint executable"))
  :write-type 'pipe
  :command `(,proselint-exec "check" "--output-format" "json")
  :generator
  ;; {"result": {"<stdin>": {"diagnostics": [...]}}}
  (alist-get 'diagnostics
             (cdar
              (alist-get 'result
                         (car
                          (flymake-collection-parse-json
                           (buffer-substring-no-properties
                            (point-min) (point-max)))))))
  :enumerate-parser
  ;; span holds 1-based character offsets with an exclusive end, which
  ;; are buffer positions since the whole (widened) buffer is piped
  (let-alist it
    (list flymake-collection-source
          (car .span)
          (cadr .span)
          :warning
          (concat (propertize .check_path 'face 'flymake-collection-diag-id)
                  " " .message))))

(provide 'ff-flymake-proselint)

;;; ff-flymake-proselint.el ends here
