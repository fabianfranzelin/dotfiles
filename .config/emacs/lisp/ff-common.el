;;; ff-common.el --- Common functions -*- lexical-binding: t; -*-

;;; Commentary:
;; Common functions that are used throughout the configuration.

;;; Code:

(defun ff/search-replace (file-path from-str to-str)
  "Replace all literal occurrences of FROM-STR by TO-STR in FILE-PATH.
Does nothing when FROM-STR or TO-STR is nil."
  (when (and from-str to-str)
    (with-temp-file file-path
      (insert-file-contents file-path)
      (goto-char (point-min))
      (while (search-forward from-str nil t)
        (replace-match to-str t t)))))

;; -------------------------------------------------------------------
;; Machine specific settings
(defconst ff/work-machine-name "FEWI-C-0007J"
  "Host name of the work laptop.")

(defconst ff/home-machine-name "pauline"
  "Host name of the home workstation.")

(defun ff/work-machine-p ()
  "Return non-nil when running on the work laptop."
  (string= (system-name) ff/work-machine-name))

(defun ff/home-machine-p ()
  "Return non-nil when running on the home workstation."
  (string= (system-name) ff/home-machine-name))

(provide 'ff-common)

;;; ff-common.el ends here
