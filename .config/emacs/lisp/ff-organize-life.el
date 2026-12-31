;;; ff-organize-life --- Set up Org-Mode for Emacs -*- lexical-binding: t; -*-
;;; Commentary:
;;; Sets up org-mode for Emacs

;;; Code:
;; -------------------------------------------------------------------
;; Org
;; -------------------------------------------------------------------
(defun ff/create-folder-and-return (dir)
  "Create folder if it does not exist and return its name.
DIR: directory path"
  (unless (file-exists-p dir) (make-directory dir t))
  (expand-file-name dir))

(defvar org-roam-dailies-directory)
(defvar org-state)
(defvar org-last-state)

;; -------------------------------------------------------------------
;; Task workflow (GTD style, see https://config.daviwil.com/workflow)
;;
;; Every note file with open tasks is a project. A project should
;; always have a NEXT action (or a WAIT); projects with only TODOs
;; are "stuck" and show up in the dashboard and the weekly review.
;; New things land in the inbox and are refiled from there.
;; -------------------------------------------------------------------
(defvar ff/org-stale-days 90
  "Open tasks created more than this many days ago are stale.")

(defun ff/org-inbox-file ()
  "Return the inbox file of the current org directory.
Based on `org-directory' rather than `org-roam-dailies-directory',
which `ff/org-set-roam-directory' may point at another project."
  (expand-file-name "notes/journal/inbox.org" org-directory))

(defun ff/org-inbox-p ()
  "Return non-nil if the current buffer visits the inbox."
  (when-let* ((file (buffer-file-name (buffer-base-buffer))))
    (string= (expand-file-name file) (ff/org-inbox-file))))

(defvar-local ff/org-agenda--context nil
  "Cache of `ff/org-agenda-context' as (MODIFICATION-TICK . NAME).")

(defun ff/org-agenda-context ()
  "Return a short project name for the agenda entry at point.
This is the #+title of the file without a trailing date, or the
category if the file has no title."
  (let ((tick (buffer-chars-modified-tick)))
    (cond
     ;; e.g. time grid lines, evaluated in the agenda buffer
     ((not (derived-mode-p 'org-mode)) "")
     ((eql (car ff/org-agenda--context) tick) (cdr ff/org-agenda--context))
     (t
      (let ((title (cadr (assoc "TITLE" (org-collect-keywords '("TITLE"))))))
        (cdr (setq ff/org-agenda--context
                   (cons tick
                         (truncate-string-to-width
                          (if title
                              (replace-regexp-in-string " *([0-9]\\{4\\}-[^)]*)\\'" "" title)
                            (or (org-get-category) ""))
                          16 nil nil "…")))))))))

(defun ff/org-entry-created-time ()
  "Return when the entry at point was created, or nil if unknown.
Uses the CREATED property, then the first inactive timestamp of the
entry, then the date prefix of org-roam file names."
  (save-excursion
    (org-back-to-heading t)
    (let ((created (org-entry-get nil "CREATED"))
          (end (save-excursion (outline-next-heading) (point)))
          (file (buffer-file-name (buffer-base-buffer))))
      (cond
       ;; a malformed CREATED must not break the whole agenda
       (created (ignore-errors (org-time-string-to-time created)))
       ((re-search-forward org-ts-regexp-inactive end t)
        (org-time-string-to-time (match-string 0)))
       ((and file (string-match "\\`\\([0-9]\\{4\\}\\)\\([0-9]\\{2\\}\\)\\([0-9]\\{2\\}\\)[0-9]\\{4\\}-"
                                (file-name-nondirectory file)))
        (let ((date (mapcar (lambda (n) (string-to-number (match-string n (file-name-nondirectory file))))
                            '(1 2 3))))
          (encode-time (list 0 0 0 (nth 2 date) (nth 1 date) (nth 0 date) nil -1 nil))))))))

(defun ff/org-agenda-skip-inbox ()
  "Skip the inbox in agenda views."
  (when (ff/org-inbox-p) (point-max)))

(defun ff/org-agenda-skip-unless-stuck ()
  "Skip all but the first open TODO of stuck project files.
A file is stuck when it has open TODOs but neither a NEXT nor a WAIT
entry.  The inbox is never stuck."
  (let ((case-fold-search nil))
    (when (or (ff/org-inbox-p)
              (save-excursion
                (goto-char (point-min))
                (re-search-forward "^\\*+ \\(NEXT\\|WAIT\\) " nil t))
              (save-excursion
                (org-back-to-heading t)
                (re-search-backward "^\\*+ TODO " nil t)))
      (point-max))))

(defun ff/org-agenda-skip-unless-stale ()
  "Skip entries created within the last `ff/org-stale-days' days.
Entries without any creation date count as stale."
  (let ((created (ff/org-entry-created-time)))
    (when (and created
               (time-less-p (time-subtract nil (days-to-time ff/org-stale-days))
                            created))
      (save-excursion (or (outline-next-heading) (point-max))))))

(defun ff/org-set-created-property ()
  "Add a CREATED property when a plain heading becomes a task."
  (when (and (string-empty-p (or org-last-state ""))
             (member org-state org-not-done-keywords)
             (not (org-entry-get nil "CREATED")))
    (org-entry-put nil "CREATED" (format-time-string (org-time-stamp-format t t)))))

(defun ff/org-promote-next-action ()
  "Offer to promote a TODO to NEXT once the last NEXT of a file is closed."
  (when (and (equal org-last-state "NEXT")
             (member org-state org-done-keywords)
             (not (org-get-repeat))
             (not noninteractive))
    (let (candidates)
      (save-excursion
        (save-restriction
          (widen)
          (goto-char (point-min))
          (unless (let ((case-fold-search nil))
                    (re-search-forward "^\\*+ NEXT " nil t))
            (org-map-entries
             (lambda ()
               (push (cons (org-get-heading t t t t) (point-marker)) candidates))
             "/TODO"))))
      (when candidates
        (setq candidates (nreverse candidates))
        ;; RET picks the preselected candidate in vertico, so skipping
        ;; is done with C-g, which must not abort the state change
        (let ((choice (condition-case nil
                          (completing-read "Promote to NEXT (C-g to skip): "
                                           candidates nil t)
                        (quit nil))))
          (when-let* ((marker (cdr (assoc choice candidates))))
            (save-excursion
              (goto-char marker)
              (org-todo "NEXT"))))
        (dolist (candidate candidates)
          (set-marker (cdr candidate) nil))))))

(defun ff/org-read-project-tag ()
  "Read a project tag and return it as a #+filetags value.
Offers the tags already used in org-roam; empty input returns \"\"."
  (let ((tag (replace-regexp-in-string
              "[^[:alnum:]_@#%]+" "_"
              (downcase (string-trim
                         (completing-read "Project tag (empty for none): "
                                          (org-roam-tag-completions)))))))
    (if (string-empty-p tag) "" (format ":%s:" tag))))

(defun ff/org-agenda-custom-commands ()
  "Return the custom agenda commands for the current org directory."
  (let ((inbox `((org-agenda-overriding-header "Inbox (refile)")
                 (org-agenda-files '(,(ff/org-inbox-file)))))
        (stuck '((org-agenda-overriding-header "Stuck Projects (no NEXT or WAIT)")
                 (org-agenda-skip-function #'ff/org-agenda-skip-unless-stuck))))
    `(("d" "Dashboard"
       ((agenda "" ((org-agenda-span 'day)
                    (org-deadline-warning-days 14)))
        (todo "NEXT" ((org-agenda-overriding-header "Next Actions")))
        (todo "WAIT" ((org-agenda-overriding-header "Waiting")))
        (tags "LEVEL=2-TODO=\"DONE\"-TODO=\"DISCARD\"" ,inbox)
        (todo "TODO" ,stuck)))
      ("w" "Weekly Review"
       ((agenda "" ((org-agenda-overriding-header "Last Week")
                    (org-agenda-span 8)
                    (org-agenda-start-day "-7d")
                    (org-agenda-start-on-weekday nil)
                    (org-agenda-show-log t)
                    (org-agenda-log-mode-items '(closed))))
        (tags "LEVEL=2-TODO=\"DONE\"-TODO=\"DISCARD\"" ,inbox)
        (todo "TODO" ,stuck)
        (todo "TODO|NEXT|WAIT"
              ((org-agenda-overriding-header
                (format "Stale (older than %d days)" ff/org-stale-days))
               (org-agenda-skip-function #'ff/org-agenda-skip-unless-stale)))
        (todo "NEXT|WAIT|TODO"
              ((org-agenda-overriding-header "All Open Tasks by Project")
               (org-agenda-skip-function #'ff/org-agenda-skip-inbox)
               (org-agenda-sorting-strategy '(category-keep))))))
      ("n" "Next Tasks"
       ((agenda "" ((org-deadline-warning-days 7)))
        (todo "NEXT"
              ((org-agenda-overriding-header "Next Tasks")))))
      ("A" "Agenda and all TODOs"
       ((agenda "")
        (alltodo ""))))))

(defun ff/org-apply-directory (dir)
  "Point org, org-roam, the agenda and citar at org directory DIR.
DIR holds a notes/ folder with the org-roam notes, the journal (with
the inbox), the literature notes and the bibliography."
  (let* ((dir (ff/create-folder-and-return dir))
         (notes (ff/create-folder-and-return (expand-file-name "notes" dir)))
         (journal (ff/create-folder-and-return (expand-file-name "journal" notes)))
         (references (expand-file-name "references" notes))
         (bib (file-truename (expand-file-name "bib/references.bib" notes))))
    (customize-set-variable 'org-directory dir)
    (customize-set-variable 'org-agenda-files
                            (append (list notes journal)
                                    (when (file-directory-p references)
                                      (list references))))
    (customize-set-variable 'org-roam-directory notes)
    (customize-set-variable 'org-roam-dailies-directory journal)
    (customize-set-variable 'org-roam-db-location (expand-file-name "org-roam.db" notes))
    (customize-set-variable 'org-download-image-dir (expand-file-name "images/download" notes))
    (customize-set-variable 'org-cite-global-bibliography (list bib))
    (customize-set-variable 'citar-bibliography (list bib))
    (customize-set-variable 'citar-notes-paths (list notes))
    (customize-set-variable 'org-agenda-custom-commands (ff/org-agenda-custom-commands))))

(ff/org-apply-directory "~/workspace/org")

(defun ff/org-switch-directory ()
  "Switch between personal and work org directory."
  (interactive)
  (let ((dir (expand-file-name
              (if (string= (file-name-nondirectory (directory-file-name org-directory)) "org")
                  "~/workspace/org_personal"
                "~/workspace/org"))))
    (unless (file-directory-p dir)
      (user-error "Org directory does not exist: %s" dir))
    (ff/org-apply-directory dir)
    (org-roam-db-sync)
    (message "Update main org folder to %s" dir)))

(defun ff/org-set-roam-directory (dir)
  "Switch the active `org-roam-directory' to DIR.
Like `ff/org-switch-directory', but retargets only the org-roam
side (directory, dailies, db location) so that only DIR is visible
to `org-roam-node-find' / `org-roam-db-sync'. Intended to be called
from a project's `.dir-locals.el' so that opening a project scopes
org-roam to that project's notes."
  (interactive "DOrg-roam directory: ")
  (when (and dir (file-directory-p dir))
    (customize-set-variable 'org-roam-directory (expand-file-name dir))
    (customize-set-variable 'org-roam-dailies-directory
                            (expand-file-name "journal" org-roam-directory))
    (customize-set-variable 'org-roam-db-location
                            (expand-file-name "org-roam.db" org-roam-directory))
    (when (fboundp 'org-roam-db-sync)
      (org-roam-db-sync))
    (message "org-roam directory -> %s" org-roam-directory)))

(use-package org
  :straight (:type built-in)
  :demand t
  :hook
  ;; clocking
  (org-timer-set . org-clock-in)
  (org-babel-after-execute . org-link-preview-region)
  ;; auto align tags
  (org-mode . (lambda () (add-hook 'before-save-hook 'org-align-tags nil 'local)))
  (org-mode . ff/configure-prose-flymake)
  (org-mode . flymake-mode)
  ;; task workflow
  (org-after-todo-state-change . ff/org-set-created-property)
  (org-after-todo-state-change . ff/org-promote-next-action)
  :custom
  ;; Todo types
  ;;     TODO    - A task that should be done at some point
  ;;     NEXT    - The next action of a project
  ;;     WAIT    - Waiting for someone else (asks for whom/what)
  ;;     DONE    - It's done!
  ;;     DISCARD - Won't be done (asks for a reason)
  (org-todo-keywords
   '((sequence "TODO(t)" "NEXT(n)" "WAIT(w@/!)" "|" "DONE(d)" "DISCARD(c@)")))
  (org-todo-keyword-faces
   '(("NEXT" . (:foreground "orange red" :weight bold))
     ("WAIT" . (:foreground "HotPink2" :weight bold))))
  ;; M-S-RET runs the state change hooks, which add CREATED
  (org-treat-insert-todo-heading-as-state-change t)
  (org-log-done 'time)
  (org-log-into-drawer t)
  ;; refile into any heading of the agenda files
  (org-refile-targets '((nil :maxlevel . 3) (org-agenda-files :maxlevel . 2)))
  (org-refile-use-outline-path 'file)
  (org-outline-path-complete-in-steps nil)
  (org-refile-allow-creating-parent-nodes 'confirm)
  ;; agenda
  (org-agenda-window-setup 'current-window)
  (org-agenda-span 'week)
  (org-agenda-skip-scheduled-if-done t)
  (org-agenda-skip-deadline-if-done t)
  (org-agenda-todo-ignore-scheduled 'future)
  (org-agenda-prefix-format
   '((agenda . " %i %-17(ff/org-agenda-context)%?-12t% s")
     (todo . " %i %-17(ff/org-agenda-context)")
     (tags . " %i %-17(ff/org-agenda-context)")
     (search . " %i %-17(ff/org-agenda-context)")))
  (org-columns-default-format
   "%20CATEGORY(Category) %65ITEM(Task) %TODO %6Effort(Estim){:}  %6CLOCKSUM(Clock) %TAGS")
  ;; disable isearch when using org-goto
  (org-goto-auto-isearch nil)
  ;; use relative paths for links
  (org-link-file-path-type 'adaptive)
  ;; highlight latex
  (org-highlight-latex-and-related '(latex))
  ;; do not visualize subscripts in org-mode buffers
  (org-use-sub-superscripts '{})
  ;; use relative path when attaching files
  (org-attach-dir-relative t)
  (org-export-allow-bind-keywords t)
  :config
  (require 'org-indent)

  ;; Rewrite org timestamps to human-readable dates during export
  (defun ff/rewrite-org-dates (_backend)
    "Replace org date stamps <YYYY-MM-DD Day> with locale-appropriate format.
German (de): DD.MM.YYYY, English/American (en): MM/DD/YYYY."
    (let ((lang (or (save-excursion
                      (goto-char (point-min))
                      (when (re-search-forward "^#\\+LANGUAGE:[ \t]+\\(\\S-+\\)" nil t)
                        (match-string 1)))
                    "en")))
      (goto-char (point-min))
      (while (re-search-forward "<\\([0-9]\\{4\\}\\)-\\([0-9]\\{2\\}\\)-\\([0-9]\\{2\\}\\) [A-Za-z]\\{2,3\\}>" nil t)
        (let ((year (match-string 1))
              (month (match-string 2))
              (day (match-string 3)))
          (replace-match
           (cond
            ((string= lang "de") (format "%s.%s.%s" day month year))
            (t (format "%s/%s/%s" month day year))))))))

  (add-hook 'org-export-before-parsing-functions #'ff/rewrite-org-dates)

  ;; org-babel
  (org-babel-do-load-languages
   'org-babel-load-languages
   '((emacs-lisp . t)
     (python . t)
     (shell . t)
     (R . t)
     (org . t)
     (latex . t)
     (dot . t)
     (gnuplot . t)
     (plantuml . t)
     (js . t)))
  (push '("conf-unix" . conf-unix) org-src-lang-modes)

  ;; evaluate source blocks of my own files without confirmation, but
  ;; ask for files of others (e.g. cloned repositories)
  (defun ff/org-confirm-babel-evaluate (_lang _body)
    "Ask before evaluating code blocks outside `ff/trusted-directories'."
    (not (ff/trusted-file-p (or (buffer-file-name (buffer-base-buffer))
                                default-directory))))
  (customize-set-variable 'org-confirm-babel-evaluate #'ff/org-confirm-babel-evaluate)

  ;; Navigate the calendar of the date prompt with f/b (day), n/p (week),
  ;; F/B (month) and N/P (year).  The keys only navigate while the prompt
  ;; is empty, otherwise they insert themselves so "+2fri" can be typed.
  (defun ff/org-read-date-nav (command)
    "Return a command calling COMMAND if the prompt is empty, else self-insert."
    (lambda ()
      (interactive)
      (if (string-blank-p (minibuffer-contents))
          (call-interactively command)
        (call-interactively #'self-insert-command))))

  (pcase-dolist (`(,key . ,command)
                 '(("f" . org-calendar-forward-day)
                   ("b" . org-calendar-backward-day)
                   ("n" . org-calendar-forward-week)
                   ("p" . org-calendar-backward-week)
                   ("F" . org-calendar-forward-month)
                   ("B" . org-calendar-backward-month)
                   ("N" . org-calendar-forward-year)
                   ("P" . org-calendar-backward-year)))
    (keymap-set org-read-date-minibuffer-local-map key
                (ff/org-read-date-nav command)))
  :bind
  (:map global-map
        ("C-x n b" . ff/org-switch-directory)
        :map org-mode-map
        ;; disable these two keys since they are taken by zoom-frm
        ("C-c +" . nil)
        ("C-c -" . nil)))

;; Navigate the calendar with the same keys as the org date prompt:
;; f/b (day), n/p (week), F/B (month) and N/P (year).  The "print date
;; in other calendars" prefix previously on "p" moves to "C-c p".
(use-package calendar
  :config
  (keymap-set calendar-mode-map "C-c p" (keymap-lookup calendar-mode-map "p"))
  (pcase-dolist (`(,key . ,command)
                 '(("f" . calendar-forward-day)
                   ("b" . calendar-backward-day)
                   ("n" . calendar-forward-week)
                   ("p" . calendar-backward-week)
                   ("F" . calendar-forward-month)
                   ("B" . calendar-backward-month)
                   ("N" . calendar-forward-year)
                   ("P" . calendar-backward-year)))
    (keymap-set calendar-mode-map key command)))

(defvar vertico-preselect)

;; Org's tag completion tables lack completion boundaries, so they only
;; work with the basic completion style (see the vertico README).
(defun ff/vertico-enforce-basic-completion (&rest args)
  "Call ARGS with the basic completion style preferred in the minibuffer."
  (minibuffer-with-setup-hook
      (:append
       (lambda ()
         (let ((map (make-sparse-keymap)))
           (keymap-set map "<tab>" #'minibuffer-complete)
           (use-local-map (make-composed-keymap (list map) (current-local-map))))
         (setq-local completion-styles (cons 'basic completion-styles)
                     vertico-preselect 'prompt)))
    (apply args)))

(with-eval-after-load 'vertico
  (advice-add #'org-make-tags-matcher :around #'ff/vertico-enforce-basic-completion)
  (advice-add #'org-agenda-filter :around #'ff/vertico-enforce-basic-completion))

;; use pdf-tools for org links
(use-package org-pdftools
  :hook (org-mode . org-pdftools-setup-link))

;; Allow drag and drop into Dired. For details, see enables
;; https://github.com/abo-abo/org-download
(use-package org-download
  :after org
  :hook
  ;; enables drag-and-drop in dired
  (dired-mode . org-download-enable)
  :custom
  (org-download-method 'directory)
  (org-download-image-org-width 800)
  (org-download-heading-lvl 0)
  :bind
  (:map org-mode-map
        ("C-c C-x y" . org-download-clipboard)
        ("C-c C-x Y" . org-download-yank)))

(use-package toc-org
  :after org
  :hook
  (org-mode . toc-org-mode)
  (markdown-ts-mode . toc-org-mode))

;; -------------------------------------------------------------------
;; Org modern: nice fonts, colors, etc.
;; -------------------------------------------------------------------
(use-package org-modern
  :hook
  (org-agenda-finalize . org-modern-agenda)
  :custom
  ;; Edit settings
  (org-auto-align-tags nil)
  (org-tags-column 0)
  (org-special-ctrl-a/e t)
  (org-insert-heading-respect-content t)

  ;; Org styling, hide markup etc.
  (org-hide-emphasis-markers t)
  (org-pretty-entities t)
  (org-ellipsis "…")

  ;; org-modern ignores `org-todo-keyword-faces' in the agenda
  (org-modern-todo-faces
   '(("NEXT" :background "orange red" :foreground "white" :weight bold)
     ("WAIT" :background "HotPink2" :foreground "white" :weight bold)))

  ;; Agenda styling
  (org-agenda-block-separator ?─)
  (org-agenda-time-grid
   '((daily today require-timed)
     (800 1000 1200 1400 1600 1800 2000)
     " ┄┄┄┄┄ " "┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄"))
  (org-agenda-current-time-string
   "⭠ now ─────────────────────────────────────────────────"))

;; -------------------------------------------------------------------
;; org-present
;; -------------------------------------------------------------------
(defun ff/org-present-prepare-slide ()
  "Present and prepare slide."
  (org-overview)
  (org-fold-show-entry)
  (org-fold-show-children))

(defun ff/org-present-hook ()
  "Hook for org-present-mode."
  (setq-local face-remapping-alist '((default (:height 1.5) variable-pitch)
                                     (header-line (:height 4.5) variable-pitch)
                                     (org-document-title (:height 1.75) org-document-title)
                                     (org-code (:height 1.55) org-code)
                                     (org-verbatim (:height 1.55) org-verbatim)
                                     (org-block (:height 1.25) org-block)
                                     (org-block-begin-line (:height 0.7) org-block)))
  (setq header-line-format " ")
  (org-appear-mode -1)
  (org-link-preview-region)
  (ff/org-present-prepare-slide))

(defun ff/org-present-quit-hook ()
  "Undo change made by `ff/org-present-hook'."
  (setq-local face-remapping-alist '((default variable-pitch default)))
  (setq header-line-format nil)
  (org-present-small)
  (org-link-preview-clear)
  (org-appear-mode 1))

(defun ff/org-present-prev ()
  "Go to previous slide."
  (interactive)
  (org-present-prev)
  (ff/org-present-prepare-slide))

(defun ff/org-present-next ()
  "Go to next slide."
  (interactive)
  (org-present-next)
  (ff/org-present-prepare-slide))

;; show emphasis markers (hidden by `org-hide-emphasis-markers') at point
(use-package org-appear
  :hook
  (org-mode . org-appear-mode))

(use-package org-present
  :hook
  (org-present-mode . ff/org-present-hook)
  (org-present-mode . visual-line-mode)
  (org-present-mode-quit . ff/org-present-quit-hook)
  :bind
  (:map org-present-mode-keymap
        ("C-c C-f" . ff/org-present-next)
        ("C-c C-b" . ff/org-present-prev)))

(use-package ox-reveal
  :after ox
  :demand t)

(defun ff/org-reveal-output-file-name (orig-fun extension &optional subtreep pub-dir)
  "Use the org file's base name with .html extension for reveal exports."
  (if (and (buffer-file-name)
           (string= extension ".html"))
      (let ((base (file-name-sans-extension (file-name-nondirectory (buffer-file-name))))
            (dir (or pub-dir (file-name-directory (buffer-file-name)))))
        (expand-file-name (concat base ".html") dir))
    (funcall orig-fun extension subtreep pub-dir)))

(advice-add 'org-export-output-file-name :around #'ff/org-reveal-output-file-name)

(with-eval-after-load 'ox-reveal
  (let ((html-backend (org-export-get-backend 'html)))
    (when html-backend
      ;; set the slot at runtime: `setf' on the accessor fails when ox
      ;; is not yet loaded while this form is macroexpanded
      (aset html-backend
            (cl-struct-slot-offset 'org-export-backend 'menu)
            '(104 "Export to HTML"
                  ((72 "As HTML buffer" org-html-export-as-html)
                   (104 "As HTML file" org-html-export-to-html)
                   (111 "As HTML file and open"
                        (lambda (a s v b)
                          (if a (org-html-export-to-html t s v b)
                            (org-open-file (org-html-export-to-html nil s v b)))))
                   (114 "As reveal.js file" org-reveal-export-to-html)
                   (82 "As reveal.js and browse" org-reveal-export-to-html-and-browse)
                   (115 "Subtree to reveal.js" org-reveal-export-current-subtree)))))))

(defun ff/org-reveal-slide-index ()
  "Return (H . V) slide indices for the heading at point.
Indices are 0-based, matching reveal.js URL fragment format.
Accounts for the title slide occupying index 0 when present."
  (save-excursion
    (org-back-to-heading t)
    (let* ((has-title-slide (save-excursion
                              (goto-char (point-min))
                              (not (re-search-forward
                                    "^#\\+REVEAL_TITLE_SLIDE:.*\\bnil\\b\\|^#\\+OPTIONS:.*reveal_title_slide:nil"
                                    nil t))))
           (h (if has-title-slide 0 -1))
           (v 0)
           (target (line-end-position)))
      (goto-char (point-min))
      (while (re-search-forward org-heading-regexp target t)
        (if (= (org-outline-level) 1)
            (setq h (1+ h) v 0)
          (setq v (1+ v))))
      (cons h v))))

(defun ff/org-reveal-goto-slide ()
  "Open the exported reveal.js HTML in the browser at the current slide."
  (interactive)
  (let* ((idx (ff/org-reveal-slide-index))
         (html-file (concat (file-name-sans-extension (buffer-file-name)) ".html"))
         (url (format "file://%s#/%d/%d"
                      (expand-file-name html-file)
                      (car idx) (cdr idx))))
    (unless (file-exists-p html-file)
      (user-error "HTML file not found: %s.  Export first" html-file))
    (browse-url url)))

(keymap-set org-mode-map "C-c S" #'ff/org-reveal-goto-slide)

;; -------------------------------------------------------------------
;; Serve HTML files locally (simple-httpd: see ff-programming-settings)
;; -------------------------------------------------------------------
(defvar ff/httpd-serving-file nil
  "The HTML file currently being served.")

(defun ff/serve-html-file (file)
  "Serve FILE via a local HTTP server and open it in the browser.
Stops any previously running instance first."
  (interactive "fHTML file to serve: ")
  (require 'simple-httpd)
  (httpd-stop)
  (let ((dir (file-name-directory (expand-file-name file)))
        (filename (file-name-nondirectory file)))
    (setq httpd-root dir)
    (setq ff/httpd-serving-file file)
    (httpd-start)
    (browse-url (format "http://localhost:%d/%s" httpd-port filename))
    (message "Serving %s at http://localhost:%d/%s" filename httpd-port filename)))

(defun ff/stop-serving-html ()
  "Stop the local HTTP server."
  (interactive)
  (httpd-stop)
  (setq ff/httpd-serving-file nil)
  (message "HTTP server stopped."))

(with-eval-after-load 'embark
  (keymap-set embark-file-map "W" #'ff/serve-html-file))

(defvar ff/org-roam-node-id-history nil
  "IDs of recently selected org-roam nodes, most recent first.
Unlike `org-roam-node-history' this is keyed on node IDs, so entries
stay valid when the displayed title, tags or backlink count change.")

(with-eval-after-load 'savehist
  (add-to-list 'savehist-additional-variables 'ff/org-roam-node-id-history))

(defun ff/org-roam-node-history-add (node)
  "Record NODE in `ff/org-roam-node-id-history' and return NODE."
  (when-let* (((org-roam-node-p node))
              (id (org-roam-node-id node)))
    (let ((history-delete-duplicates t))
      (add-to-history 'ff/org-roam-node-id-history id)))
  node)

(defun ff/org-roam-node-completions-history-first (completions)
  "Move COMPLETIONS of recently selected nodes to the front.
Recent nodes are ordered by `ff/org-roam-node-id-history'; all other
nodes keep the order given by `org-roam-node-default-sort'."
  (if (null ff/org-roam-node-id-history)
      completions
    (let ((rank (make-hash-table :test #'equal))
          recent rest)
      (seq-do-indexed (lambda (id idx) (puthash id idx rank))
                      ff/org-roam-node-id-history)
      (dolist (cand completions)
        (if-let* ((idx (gethash (org-roam-node-id (cdr cand)) rank)))
            (push (cons idx cand) recent)
          (push cand rest)))
      (nconc (mapcar #'cdr (sort recent #'car-less-than-car))
             (nreverse rest)))))

(with-eval-after-load 'org-roam
  (advice-add 'org-roam-node-read--completions :filter-return
              #'ff/org-roam-node-completions-history-first)
  ;; Outermost depth so that it still wraps the `:override' advice
  ;; installed by `consult-org-roam-mode'.
  (advice-add 'org-roam-node-read :filter-return
              #'ff/org-roam-node-history-add '((depth . -90))))

(defun ff/org-roam-node-visit-other-window (node-cand)
  "Visit the org-roam node behind NODE-CAND in another window.
Intended as an `embark' action for the `org-roam-node' category.
Deliberately not a command: Embark injects targets of interactive
actions through the minibuffer, which strips the `node' text
property and forces an ambiguous title lookup."
  (let ((node (or (get-text-property 0 'node node-cand)
                  (org-roam-node-from-title-or-alias
                   (string-trim
                    (substring-no-properties
                     node-cand 0 (min 80 (length node-cand))))))))
    (unless node (user-error "No org-roam node for: %s" node-cand))
    (ff/org-roam-node-history-add node)
    (org-roam-node-visit node t)
    ;; Embark runs non-interactive actions inside `with-selected-window',
    ;; which restores the original window afterwards. Select the target
    ;; window once Embark is done.
    (let ((win (selected-window)))
      (run-at-time 0 nil (lambda ()
                           (when (window-live-p win)
                             (select-window win)))))))

(with-eval-after-load 'embark
  (with-eval-after-load 'org-roam
    (defvar-keymap embark-org-roam-node-map
      :doc "Embark actions for `org-roam-node' candidates."
      :parent embark-general-map
      "o" #'ff/org-roam-node-visit-other-window)
    (add-to-list 'embark-keymap-alist '(org-roam-node . embark-org-roam-node-map))))

;; -------------------------------------------------------------------
;; Org-roam: Taking notes
;; -------------------------------------------------------------------
(defun ff/configure-org-roam-mode ()
  "Configure org-roam-mode."
  (set (make-local-variable 'completion-at-point-functions)
       '(citar-capf
         cape-dabbrev
         cape-dict)))

(use-package nov
  :mode ("\\.epub\\'" . nov-mode))

(use-package djvu
  :defer t)

(use-package org-roam
  :after org
  :demand t
  :hook
  (org-mode . ff/configure-org-roam-mode)
  :custom
  (org-roam-node-display-template
   (concat "${title:80}"
           (propertize "${tags:20}" 'face 'org-tag)
           "${category:15}"
           "${backlinkscount:6}"))
  (org-roam-database-connector 'sqlite-builtin)
  (org-roam-db-gc-threshold most-positive-fixnum)
  (org-roam-capture-templates
   '(("d" "default" plain
      "\n\n%?"
      :target (file+head "%<%Y%m%d%H%M>-${slug}.org"
                         "#+title: ${title}\n\n")
      :unnarrowed t)
     ("l" "log entry" entry
      "\n\n* %<%I:%M %p> - Log\n %U\n %a\n %i\n%?"
      :target (file+head "%<%Y%m%d%H%M>-log.org"
                         "#+title: ${title}\n\n")
      :unnarrowed t)
     ("s" "link notes" entry
      "\n\n* %<%I:%M %p> - Links\n %U\n %a\n %i\n** Description\n\n%?\n** Log Entries\n\n"
      :target (file+head "%<%Y%m%d%H%M>-link.org"
                         "#+title: ${title}\n\n")
      :unnarrowed t)
     ("p" "project note" plain
      "\n\n* %?"
      :target (file+head "%<%Y%m%d%H%M>-${slug}.org"
                         "#+title: ${title}\n#+CATEGORY: Project\n#+filetags: %(ff/org-read-project-tag)\n\n")
      :unnarrowed t)
     ("t" "work item (own file, for larger tasks)" plain
      "* TODO ${title}\n:PROPERTIES:\n:CREATED: %U\n:END:\n\n%?"
      :target (file+head "journal/%<%Y%m%d%H%M>-${slug}.org"
                         "#+title: ${title} (%<%Y-%m-%d %a>)\n#+CATEGORY: Task\n\n")
      :unnarrowed t)
     ("m" "meeting" plain
      "* Participants\n\n+ %(identity user-full-name)\n\n* Notes\n\n%?\n\n* Todos"
      :target (file+head "journal/%<%Y%m%d%H%M>-${slug}.org"
                         "#+title: ${title} (%<%Y-%m-%d %a>)\n#+CATEGORY: Meeting\n\n")
      :unnarrowed t)))
  ;; quick capture into the inbox (C-x n C), refile from there
  (org-roam-dailies-capture-templates
   '(("t" "task" entry
      "* TODO %?\n:PROPERTIES:\n:CREATED: %U\n:END:\n%a\n%i"
      :target (file+head+olp "inbox.org" "#+title: Inbox\n\n" ("Tasks")))
     ("n" "note" entry
      "* %?\n:PROPERTIES:\n:CREATED: %U\n:END:\n%i"
      :target (file+head+olp "inbox.org" "#+title: Inbox\n\n" ("Notes")))))
  :config
  ;; Keep the DB in sync on save, rename and delete of roam files
  (org-roam-db-autosync-mode 1)

  ;; Filter out attachment sections (e.g. "Drawings") from org-roam DB
  (setq org-roam-db-node-include-function
        (lambda ()
          (not (member "ATTACH" (org-get-tags)))))

  ;; better support for roam files, when using org-export
  (with-eval-after-load 'ox
    (require 'org-roam-export))
  ;; make sure that dailies are available
  (require 'org-roam-dailies)
  ;; display buffer
  (add-to-list 'display-buffer-alist
               '("\\*org-roam\\*"
                 (display-buffer-in-direction)
                 (direction . right)
                 (window-width . 0.33)
                 (window-height . fit-window-to-buffer)))

  ;; show number of backlinks when searching for notes
  ;; https://github.com/org-roam/org-roam/wiki/User-contributed-Tricks
  (cl-defmethod org-roam-node-backlinkscount ((node org-roam-node))
    (let* ((count (caar (org-roam-db-query
                         [:select (funcall count source)
                                  :from links
                                  :where (= dest $s1)
                                  :and (= type "id")]
                         (org-roam-node-id node)))))
      (format "[%d]" count)))

  ;; use marginalia when searchinf for notes
  (with-eval-after-load 'marginalia
    (customize-set-variable 'org-roam-node-annotation-function (lambda (node) (marginalia--time (org-roam-node-file-mtime node)))))
  ;; create inbox file if it does not already exist
  (dolist (file-name `(,(expand-file-name "inbox.org" org-roam-dailies-directory)))
    (unless (file-exists-p file-name)
      (make-directory (file-name-directory file-name) t)
      (with-temp-buffer
        (write-file file-name))))
  :bind
  (:map global-map
        ("C-x n i" . org-roam-node-insert)
        ("C-x n c" . org-roam-capture)
        ("C-x n C" . org-roam-dailies-capture-today)
        ("C-x n f" . org-roam-node-find)
        ("C-x n a" . org-agenda)
        :map org-mode-map
        ("C-M-i" . completion-at-point)
        ("C-c C-x t" . org-roam-tag-add)))

(use-package org-roam-ui
  :custom
  (org-roam-ui-sync-theme t)
  (org-roam-ui-browser-function 'browse-url-xdg-open)
  (org-roam-ui-open-on-start nil)
  (org-roam-ui-update-on-save t)
  :config
  ;; enabled here, since customizing the mode would load org-roam-ui
  ;; at startup
  (org-roam-ui-follow-mode 1)
  :bind
  (:map global-map
        ("C-x n u" . org-roam-ui-open)))

(use-package consult-org-roam
  :after org-roam
  :preface
  ;; Define the list of open org-roam buffers to be empty on startup
  (setq org-roam-buffer-open-buffer-list nil)
  :custom
  ;; Use `ripgrep' for searching with `consult-org-roam-search'
  (consult-org-roam-grep-func #'consult-ripgrep)
  ;; Display org-roam buffers right after non-org-roam buffers
  ;; in consult-buffer (and not down at the bottom)
  (consult-org-roam-buffer-after-buffers nil)
  :init
  ;; Activate the minor mode
  (consult-org-roam-mode 1)
  :bind
  (:map global-map
        ("C-x n G" . consult-org-roam-search)
        :map org-mode-map
        ("C-x n r" . consult-org-roam-backlinks)
        ("C-x n F" . consult-org-roam-forward-links)))

;; -------------------------------------------------------------------
;; Citations for org-files
;; -------------------------------------------------------------------
(use-package citeproc
  :defer t)

(customize-set-variable
 'org-latex-pdf-process
 '("latexmk -pdf -pdflatex='pdflatex -interaction nonstopmode' -shell-escape -bibtex %f"))

(with-eval-after-load 'ox-latex
  (add-to-list 'org-latex-classes
               '("scrartcl"
                 "\\documentclass[letterpaper]{scrartcl}"
                 ("\\section{%s}" . "\\section*{%s}")
                 ("\\subsection{%s}" . "\\subsection*{%s}")
                 ("\\subsubsection{%s}" . "\\subsubsection*{%s}")
                 ("\\paragraph{%s}" . "\\paragraph*{%s}")
                 ("\\subparagraph{%s}" . "\\subparagraph*{%s}"))))

(defun ff/citar-reference-notes-absolute-path ()
  "Load the absolute path to all literature notes."
  (concat org-roam-directory "/references"))

(use-package citar
  :after org-roam org
  :demand t
  :hook
  (LaTeX-mode . citar-capf-setup)
  (org-mode . citar-capf-setup)
  :custom
  (org-cite-insert-processor 'citar)
  (org-cite-follow-processor 'citar)
  (org-cite-activate-processor 'citar)
  (citar-at-point-function 'embark-act)
  :config
  (dolist (file-name (append citar-bibliography org-cite-global-bibliography))
    (unless (file-exists-p file-name)
      (make-directory (file-name-directory file-name) t)
      (with-temp-buffer
        (write-file file-name))))
  ;; optional: org-cite-insert is also bound to C-c C-x C-@
  :bind
  (:map global-map
        ("C-c c o" . citar-open)
        ("C-c c e" . citar-open-entry)
        ("C-c c f" . citar-open-files)
        :map org-mode-map :package org
        ("C-c c i" . org-cite-insert)))

(use-package citar-embark
  :after citar
  :demand t
  :config
  (citar-embark-mode 1))

(defun ff/load-all-bibliography-pdf-file-entries ()
  "Load all bibliography entries that contain a pdf file as file link."
  (let ((all-entries-alist nil))
    (maphash (lambda (citekey files)
               (dolist (file files)
                 (when (string-equal (file-name-extension file) "pdf")
                   (push (cons (file-name-nondirectory file) citekey) all-entries-alist))))
             (citar-get-files))
    all-entries-alist))

(defun ff/find-citekey-for-pdf-file-name (file-name)
  "Find the first citation key to which the current file is linked.
FILE-NAME: file name"
  (if file-name
      (cdr (assoc (file-name-nondirectory file-name)
                  (ff/load-all-bibliography-pdf-file-entries)))))

(defun ff/citar-get-pdf-file-name (&optional citekey)
  "Lookup a linked pdf file in the bibliography, if a citeky is given.
CITEKEY: citation key in bibliography"
  (let ((file-name-pdf nil))
    (cond ((derived-mode-p 'pdf-view-mode)
           (setq file-name-pdf (buffer-file-name)))
          (t
           ;; check whether the bibliography entry links to a pdf file
           (let ((citekey (or citekey
                              (citar-select-ref))))
             (maphash (lambda (key value)
                        (let ((file-name (car value)))
                          (when (string-equal (file-name-extension file-name) "pdf")
                            (setq file-name-pdf (car value)))))
                      (citar-get-files citekey)))))
    file-name-pdf))

(defun ff/citar-get-pdf-page-number ()
  "Get the page number to which the note refers."
  (if (derived-mode-p 'pdf-view-mode)
      (pdf-view-current-page)
    (read-number "Page: ")))

(defun ff/citar-capture-org-roam-literature-note-for-entry (citekey &optional file-name-pdf file-page)
  "Capture a literature note with org-roam using citar as subsystem.
CITEKEY: citation key in bibtex
FILE-NAME-PDF: absolute path to the file to be annotated
FILE-PAGE: page at which the annotation refers to"
  (interactive)
  ;; load citation key and open capture buffer
  (let* ((file-name-pdf (or file-name-pdf (ff/citar-get-pdf-file-name citekey)))
         (file-page (or file-page (if file-name-pdf (ff/citar-get-pdf-page-number))))
         (file-name-pdf-relative (if file-name-pdf (file-relative-name file-name-pdf (ff/citar-reference-notes-absolute-path))))
         (heading (if (and file-name-pdf (file-exists-p file-name-pdf) file-page)
                      ;; make sure to have pdf-tools installed to make this work
                      (format "[[pdf:%s::%d][Note (p. %03d)]]" file-name-pdf-relative file-page file-page)
                    (if file-page
                        ;; an actual page is available
                        (format "Note (p. %03d)" file-page)
                      ;; No pdf file at all is linked to the entry,
                      ;; so no further linking possible as of now
                      "Note")))
         (capture-heading (concat "\n* " heading "\n#+created: %U\n\n\%?"))
         (note-filename (expand-file-name (format "%s.org" citekey) (ff/citar-reference-notes-absolute-path)))
         (citekey-citar-entry (citar-get-entry citekey))
         (title (format "%s :: %s"
                        (cdr (assoc "author" citekey-citar-entry))
                        (cdr (assoc "title" citekey-citar-entry))))
         (note-header (concat "#+title: " title "\n"
                              (if file-name-pdf-relative
                                  (concat "#+document: " (format "[[file:%s]]\n" file-name-pdf-relative)))
                              "#+category: Literature\n"
                              "#+created: %U\n"
                              "#+last_modified: %U\n"
                              "\n")))
    (org-roam-capture- :node (org-roam-node-create)
                       :templates '(("n" "literature note" entry
                                     "${capture-heading}"
                                     :target (file+head
                                              "${note-filename}"
                                              "${note-header}")
                                     :empty-lines 1
                                     :unnarrowed t))
                       :info (list :capture-heading capture-heading
                                   :note-filename note-filename
                                   :note-header note-header
                                   :ref (format "@%s" citekey)))))

(defun ff/org-roam-capture-literature-note ()
  "Capture a literature note for a specific document."
  (interactive)
  ;; load citation key and open capture buffer
  (let* ((citekey (or (ff/find-citekey-for-pdf-file-name (buffer-file-name))
                      (citar-select-ref))))
    (ff/citar-capture-org-roam-literature-note-for-entry citekey)))

(defun ff/org-roam-open-literature-note ()
  "Open a literature note for a specific document."
  (interactive)
  ;; load citation key and open capture buffer
  (let* ((citekey (or (ff/find-citekey-for-pdf-file-name (buffer-file-name))
                      (citar-select-ref)))
         (note-filename (expand-file-name (format "%s.org" citekey)
                                          (ff/citar-reference-notes-absolute-path))))
    (if (file-exists-p note-filename)
        (org-open-file note-filename)
      (ff/citar-capture-org-roam-literature-note-for-entry citekey))))

(use-package citar-org-roam
  :after (citar org-roam)
  :demand t
  :config
  (citar-org-roam-mode 1)
  :bind
  (:map global-map
        ("C-x n l" . ff/org-roam-capture-literature-note)
        ("C-x n o" . ff/org-roam-open-literature-note)))

;; -------------------------------------------------------------------
;; Time blocking
;; -------------------------------------------------------------------
(use-package org-timeblock
  :custom
  (org-timeblock-span 7)
  :bind
  (:map global-map
        ("C-x n t" . org-timeblock)))

;; -------------------------------------------------------------------
;; Writing letters
;; -------------------------------------------------------------------

(with-eval-after-load 'ox
  (require 'ox-koma-letter))

(with-eval-after-load 'ox-latex
  (add-to-list 'org-latex-classes
               `("ff-letter"
                 ,(concat
                   (with-temp-buffer
                     (insert-file-contents
                      (expand-file-name "data/koma-letters/preambel.tex" emacs-config-home))
                     (buffer-string))
                   "
\[DEFAULT-PACKAGES]
\[PACKAGES]
\[EXTRA]"))))

(add-to-list 'org-latex-packages-alist '("ngerman" "babel" t) t)


;; -------------------------------------------------------------------
;; Writing curriculum with org
;; -------------------------------------------------------------------
;; moderncv loads hyperref itself at the end of the preamble, so skip
;; Org's default packages and load hyperref with the same options early
;; enough for Org's \hypersetup.
(with-eval-after-load 'ox-latex
  (add-to-list 'org-latex-classes
               '("moderncv"
                 "\\documentclass{moderncv}
\[NO-DEFAULT-PACKAGES]
\\usepackage[utf8]{inputenc}
\\usepackage[unicode]{hyperref}
\[PACKAGES]
\[EXTRA]"
                 ("\\section{%s}" . "\\section*{%s}")
                 ("\\subsection{%s}" . "\\subsection*{%s}"))))

(setq org-koma-letter-default-class "ff-letter"
      org-koma-letter-class-option-file "DIN")

(provide 'ff-organize-life)

;;; ff-organize-life.el ends here
