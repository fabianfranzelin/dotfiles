;;; ff-vertical-completion --- Set up vertical completion system with Vertico.  -*- lexical-binding: t; -*-
;;; Commentary:
;;; Sets up vertical completion system for Emacs
;;; https://github.com/daviwil/dotfiles/blob/master/Emacs.org#completion-system

;;; Code:

;; -------------------------------------------------------------------
;; Vertico
;; -------------------------------------------------------------------

(defun ff/minibuffer-backward-kill (arg)
  "Delete ARG characters or path components before point.
Like `vertico-directory-delete-char', but steps out of TRAMP paths one
part at a time:

  /ssh:user@host:dir/ -> /ssh:user@host: -> /ssh:user@ -> /ssh: -> /

Within the remote path it goes up one directory at a time, and a
remote ~/ is expanded to the remote home directory first."
  (interactive "p")
  (let* ((start (minibuffer-prompt-end))
         (input (buffer-substring-no-properties start (point))))
    (cond
     ((not minibuffer-completing-file-name)
      (delete-char (- arg)))
     ;; /method:user@host:path
     ((string-match "\\`\\(/[^/:|]+:\\)\\([^/:|@]+@\\)?\\([^/:|@]*:\\)\\(.*\\)\\'" input)
      (let ((path (match-string 4 input))
            (host-end (+ start (match-end 3)))
            (user-end (+ start (or (match-end 2) (match-end 1)))))
        (cond
         ;; /method:user@host: -> /method:user@ (or /method:)
         ((string-empty-p path)
          (delete-region user-end (point)))
         ;; typing a name: delete a character
         ((not (string-suffix-p "/" path))
          (delete-char (- arg)))
         ;; ~/ -> remote home directory, then up
         ((string-match-p "\\`~[^/]*/\\'" path)
          (delete-region start (point))
          (insert (expand-file-name input))
          (vertico-directory-up arg))
         ;; path with several directories: up one directory
         ((string-search "/" (substring path 0 -1))
          (vertico-directory-up arg))
         ;; dir/ or / -> /method:user@host:
         (t
          (delete-region host-end (point))))))
     ;; /method:user@ -> /method:
     ((string-match "\\`\\(/[^/:|]+:\\)[^/:|@]+@\\'" input)
      (delete-region (+ start (match-end 1)) (point)))
     ;; /method: -> /
     ((string-match-p "\\`/[^/:|]+:\\'" input)
      (delete-region (1+ start) (point)))
     (t
      (vertico-directory-delete-char arg)))))

(defun ff/minibuffer-move-to-dir (dir &optional fallback)
  "Replace the input by the directory DIR when completing file names.
Otherwise call FALLBACK, if non-nil."
  (cond (minibuffer-completing-file-name
         (delete-minibuffer-contents)
         (insert (substitute-in-file-name dir)))
        (fallback
         (funcall fallback))))

(defun ff/minibuffer-move-to-root ()
  "Go to the root directory when completing file names.
Otherwise move to the beginning of the line."
  (interactive)
  (ff/minibuffer-move-to-dir "/" (lambda () (move-beginning-of-line 1))))

(defun ff/minibuffer-move-to-home ()
  "Go to the home directory when completing file names."
  (interactive)
  (ff/minibuffer-move-to-dir "~/"))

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

(use-package vertico
  :hook
  (after-init . vertico-mode)
  :custom
  (vertico-count 10)
  (vertico-cycle t)
  ;; Support opening new minibuffers from inside existing minibuffers.
  (enable-recursive-minibuffers t)
  ;; Hide commands in M-x which do not work in the current mode.  Vertico
  ;; commands are hidden in normal buffers. This setting is useful beyond
  ;; Vertico.
  (read-extended-command-predicate #'command-completion-default-include-p)
  ;; Do not allow the cursor in the minibuffer prompt
  (minibuffer-prompt-properties
   '(read-only t cursor-intangible t face minibuffer-prompt))
  :config
  (custom-set-faces '(vertico-current ((t (:background "#3a3f5a")))))
  (advice-add #'org-make-tags-matcher :around #'ff/vertico-enforce-basic-completion)
  (advice-add #'org-agenda-filter :around #'ff/vertico-enforce-basic-completion)
  :bind
  (:map vertico-map
        ("C-q" . vertico-exit)
        ("C-j" . vertico-exit-input)
        :map minibuffer-local-map
        ("C-l" . ff/minibuffer-backward-kill)
        ("C-a" . ff/minibuffer-move-to-root)
        ("C-o" . ff/minibuffer-move-to-home)
        ;; disable arrow keys, we are in Emacs
        ("<left>" . nil)
        ("<right>" . nil)
        ("<up>" . nil)
        ("<down>" . nil)))

;; Edit file paths by directory
(use-package vertico-directory
  :straight nil
  :after vertico
  :hook
  ;; typing ~/ or / after a path jumps to the home or root directory
  (rfn-eshadow-update-overlay . vertico-directory-tidy)
  :bind
  (:map vertico-map
        ("DEL" . vertico-directory-delete-char)
        ("M-DEL" . vertico-directory-delete-word)))

;; Repeat the last minibuffer session with M-R, also after a restart
(use-package vertico-repeat
  :straight nil
  :after vertico
  :hook
  (minibuffer-setup . vertico-repeat-save)
  :bind
  ("M-R" . vertico-repeat)
  :config
  (with-eval-after-load 'savehist
    (add-to-list 'savehist-additional-variables 'vertico-repeat-history)))

;; Per command/category display modes
(use-package vertico-multiform
  :straight nil
  :after vertico
  :config
  (vertico-multiform-mode 1)
  ;; spelling suggestions of `jinx-correct' (M-$) in a grid
  (add-to-list 'vertico-multiform-categories
               '(jinx grid (vertico-grid-annotate . 20)))
  (add-to-list 'vertico-multiform-commands '(consult-ripgrep buffer)))

;; fuzzy completion; prefix a word with ~ for flex matching
(use-package orderless
  :custom
  (completion-styles '(orderless basic))
  (completion-category-defaults nil)
  (completion-category-overrides '((file (styles basic partial-completion)))))

;; Save history during sessions so that vertico can pick up the latest
;; used ones
(use-package savehist
  :straight (:type built-in)
  :hook
  (after-init . savehist-mode))

;; -------------------------------------------------------------------
;; Corfu and Cape
;; -------------------------------------------------------------------
(use-package corfu
  ;; Optional customizations
  :custom
  (corfu-cycle t)                ;; Enable cycling for `corfu-next/previous'
  (corfu-auto t)                 ;; Enable auto completion
  ;; (corfu-separator ?\s)          ;; Orderless field separator
  ;; (corfu-quit-at-boundary nil)   ;; Never quit at completion boundary
  ;; (corfu-quit-no-match nil)      ;; Never quit, even if there is no match
  ;; (corfu-preview-current nil)    ;; Disable current candidate preview
  (corfu-preselect 'first)    ;; Preselect the first candidate in the prompt
  ;; (corfu-on-exact-match nil)     ;; Configure handling of exact matches
  ;; (corfu-echo-documentation nil) ;; Disable documentation in the echo area
  (corfu-scroll-margin 5)        ;; Use scroll margin
  (corfu-auto-prefix 3)
  ;; Enable indentation+completion using the TAB key.
  ;; `completion-at-point' is often bound to M-TAB.
  (tab-always-indent 'complete)
  ;; TAB cycle if there are only few candidates
  (completion-cycle-threshold 3)
  ;; Disable Ispell completion function. As an alternative,
  ;; try `cape-dict'.
  (text-mode-ispell-word-completion nil)
  (corfu-min-width 20)
  :hook
  (after-init . global-corfu-mode)
  :config
  (setq global-corfu-minibuffer
        (lambda ()
          (not (or (bound-and-true-p vertico--input)
                   (eq (current-local-map) read-passwd-map)))))
  ;; move candidates to minibuffer
  (defun ff/corfu-move-to-minibuffer ()
    "Move the corfu candidates to the minibuffer."
    (interactive)
    (pcase completion-in-region--data
      (`(,beg ,end ,table ,pred ,extras)
       (let ((completion-extra-properties extras)
             completion-cycle-threshold completion-cycling)
         (consult-completion-in-region beg end table pred)))))
  (keymap-set corfu-map "M-m" #'ff/corfu-move-to-minibuffer)
  (add-to-list 'corfu-continue-commands #'ff/corfu-move-to-minibuffer)

  (setq corfu-popupinfo-delay '(1.25 . 0.5))
  (corfu-popupinfo-mode 1) ; shows documentation after `corfu-popupinfo-delay'

  ;; Sort by input history (no need to modify `corfu-sort-function').
  (with-eval-after-load 'savehist
    (corfu-history-mode 1)
    (add-to-list 'savehist-additional-variables 'corfu-history))

  :bind(:map corfu-map
             ("C-j" . corfu-next)
             ("C-f" . corfu-insert)))
;; Use this and enable corfu-separator for fuzzy function finding
;; ("SPC" . corfu-insert-separator)))

;; Use Dabbrev with Corfu!
(use-package dabbrev
  :straight (:type built-in)
  ;; Swap M-/ and C-M-/
  :bind (("M-/" . dabbrev-completion)
         ("C-M-/" . dabbrev-expand))
  :config
  (add-to-list 'dabbrev-ignored-buffer-regexps "\\` ")
  ;; Since 29.1, use `dabbrev-ignored-buffer-regexps' on older.
  (add-to-list 'dabbrev-ignored-buffer-modes 'doc-view-mode)
  (add-to-list 'dabbrev-ignored-buffer-modes 'pdf-view-mode)
  (add-to-list 'dabbrev-ignored-buffer-modes 'tags-table-mode))

;; Add extensions
(use-package cape
  ;; Bind dedicated completion commands
  :bind (("C-c a p" . completion-at-point) ;; capf
         ("C-c a t" . complete-tag)        ;; etags
         ("C-c a d" . cape-dabbrev)        ;; or dabbrev-completion
         ("C-c a h" . cape-history)
         ("C-c a f" . cape-file)
         ("C-c a k" . cape-keyword)
         ("C-c a s" . cape-elisp-symbol)
         ("C-c a e" . cape-elisp-block)
         ("C-c a a" . cape-abbrev)
         ("C-c a l" . cape-line)
         ("C-c a w" . cape-dict)
         ("C-c a :" . cape-emoji)
         ("C-c a \\" . cape-tex)
         ("C-c a _" . cape-tex)
         ("C-c a ^" . cape-tex)
         ("C-c a &" . cape-sgml)
         ("C-c a r" . cape-rfc1345))
  :init
  ;; Add `completion-at-point-functions', used by `completion-at-point'.
  (add-to-list 'completion-at-point-functions #'cape-dabbrev)
  (add-to-list 'completion-at-point-functions #'cape-file)
  (add-to-list 'completion-at-point-functions #'cape-elisp-block))

;; -------------------------------------------------------------------
;; Consult
;; -------------------------------------------------------------------
(use-package consult
  ;; Enable automatic preview at point in the *Completions* buffer. This is
  ;; relevant when you use the default completion UI.
  :hook
  (completion-list-mode . consult-preview-at-point-mode)
  :init
  ;; Optionally configure the register formatting. This improves the register
  ;; preview for `consult-register', `consult-register-load',
  ;; `consult-register-store' and the Emacs built-ins.
  (setq register-preview-delay 0.5
        register-preview-function #'consult-register-format)

  ;; Optionally tweak the register preview window.
  ;; This adds thin lines, sorting and hides the mode line of the window.
  (advice-add #'register-preview :override #'consult-register-window)

  ;; Use Consult to select xref locations with preview
  (setq xref-show-xrefs-function #'consult-xref
        xref-show-definitions-function #'consult-xref)

  :custom
  ;; narrow consult-buffer etc. by type: "b SPC" buffers, "f SPC" files, ...
  (consult-narrow-key "<")

  :config
  ;; Previewing files and grep hits visits the file (major mode, hooks,
  ;; ...), so only preview once the selection rests for a moment.
  (consult-customize
   consult-ripgrep consult-git-grep consult-grep consult-bookmark
   consult-recent-file consult-xref
   consult-source-bookmark consult-source-recent-file
   consult-source-project-recent-file-hidden
   :preview-key '(:debounce 0.4 any))

  :bind
  (:map global-map
	("C-s" . consult-line)
        ("C-c i" . consult-imenu)
        ("M-y" . consult-yank-replace)
        ;; C-x bindings (ctl-x-map)
        ("C-x M-:" . consult-complex-command)     ;; orig. repeat-complex-command
        ("C-x b" . consult-buffer)                ;; orig. switch-to-buffer
        ("C-x 4 b" . consult-buffer-other-window) ;; orig. switch-to-buffer-other-window
        ("C-x 5 b" . consult-buffer-other-frame)  ;; orig. switch-to-buffer-other-frame
        ("C-x r b" . consult-bookmark)            ;; orig. bookmark-jump
        ("C-x p b" . consult-project-buffer)      ;; orig. project-switch-to-buffer
        ;; M-g bindings (goto-map)
        ("M-g e" . consult-compile-error)
        ("M-g f" . consult-flymake)               ;; Alternative: consult-flycheck
        ;; ("M-g g" . consult-goto-line)             ;; orig. goto-line
        ;; ("M-g M-g" . consult-goto-line)           ;; orig. goto-line
        ("M-g o" . consult-outline)               ;; Alternative: consult-org-heading
        ("M-g m" . consult-mark)
        ("M-g k" . consult-global-mark)
        ("M-g i" . consult-imenu)
        ("M-g I" . consult-imenu-multi)
        ;; M-s bindings (search-map)
        ("M-s d" . consult-find)
        ("M-s D" . consult-locate)
        ("M-s g" . consult-grep)
        ("M-s G" . consult-git-grep)
        ("M-s r" . consult-ripgrep)
        ("M-s l" . consult-line)
        ("M-s L" . consult-line-multi)
        ("M-s k" . consult-keep-lines)
        ("M-s u" . consult-focus-lines)
        :map minibuffer-local-map
        ("M-y" . yank-pop)
        ("C-s" . consult-history)))

(use-package consult-dir
  :commands consult-dir
  :config
  (add-to-list 'consult-dir-sources 'consult-dir--source-tramp-ssh t)
  ;; this works also with bookmarks; set them with C-x r m
  :bind (("C-x C-d" . consult-dir)
         :map vertico-map
         ("C-x C-d" . consult-dir)
         ("C-x C-j" . consult-dir-jump-file)))

;; -------------------------------------------------------------------
;; Embark & Marginalia: https://github.com/oantolin/embark
;; -------------------------------------------------------------------
;; Enable richer annotations using the Marginalia package
(use-package marginalia
  ;; There is not space for marginalia on small screens, hence, I
  ;; disable it there (see `ff/apply-screen-size-settings')
  :after vertico
  :custom
  (marginalia-field-width 150)       ;; up from default 80
  (marginalia-align-offset 10)       ;; small gap before annotations
  :hook
  (vertico-mode . (lambda () (marginalia-mode (if (ff/is-mobile) -1 1))))
  :bind
  (:map minibuffer-local-map
        ("M-A" . marginalia-cycle)))

(defun ff/sudo-find-file (file)
  "Open FILE as root."
  (interactive "FOpen file as root: ")
  (when (file-writable-p file)
    (user-error "File is user writeable, aborting sudo"))
  (find-file (if (file-remote-p file)
                 (concat "/" (file-remote-p file 'method) ":"
                         (file-remote-p file 'user) "@" (file-remote-p file 'host)
                         "|sudo:root@"
                         (file-remote-p file 'host) ":" (file-remote-p file 'localname))
               (concat "/sudo:root@localhost:" (expand-file-name file)))))

(use-package embark
  :config
  ;; Optionally replace the key help with a completing-read interface
  (setq prefix-help-command #'embark-prefix-help-command)
  ;; Hide the mode line of the Embark live/completions buffers
  (add-to-list 'display-buffer-alist
               '("\\`\\*Embark Collect \\(Live\\|Completions\\)\\*"
                 nil
                 (window-parameters (mode-line-format . none))))

  ;; Only show the target in the prompt, no action window; after C-.
  ;; press C-h (`embark-help-key') to list and search all actions
  (setq embark-indicators
        '(embark-minimal-indicator
          embark-highlight-indicator
          embark-isearch-highlight-indicator))
  :bind
  (:map global-map
        ("C-." . embark-act)
        ("C-," . embark-act-all)
        ("C-h B" . embark-bindings)
        :map minibuffer-local-map
        ("C-." . embark-act)
        ("C-," . embark-act-all)
        :map embark-file-map
        ("S" . ff/sudo-find-file)))

(use-package embark-consult
  :after (embark consult)
  ;; if you want to have consult previews as you move around an
  ;; auto-updating embark collect buffer
  :hook
  (embark-collect-mode . consult-preview-at-point-mode)
  :config
  ;; consult-ripgrep/consult-grep candidates have the `consult-grep'
  ;; category, which has no action keymap by default. Add one with
  ;; "o" to jump to the exact match in another window.
  (defun ff/embark-consult-goto-grep-other-window (location)
    "Jump to the grep match LOCATION (file, line, column) in another window."
    (defvar consult--buffer-display)
    (let ((consult--buffer-display #'switch-to-buffer-other-window))
      (embark-consult-goto-grep location))
    ;; Embark runs non-interactive actions inside `with-selected-window',
    ;; which restores the original window afterwards. Select the target
    ;; window once Embark is done.
    (let ((win (selected-window)))
      (run-at-time 0 nil (lambda ()
                           (when (window-live-p win)
                             (select-window win))))))

  (defvar-keymap ff/embark-consult-grep-map
    :doc "Embark actions for `consult-grep' candidates (e.g. consult-ripgrep)."
    :parent embark-general-map
    "o" #'ff/embark-consult-goto-grep-other-window)

  (add-to-list 'embark-keymap-alist
               '(consult-grep ff/embark-consult-grep-map))
  :bind
  (:map embark-file-map
        ("g" . consult-grep)))


(provide 'ff-vertical-completion)

;;; ff-vertical-completion.el ends here
