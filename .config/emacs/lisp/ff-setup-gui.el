;;; ff-setup-gui.el --- Setup user interface -*- lexical-binding: t; -*-

;;; Commentary:
;; Configuration for user interface

;;; Code:

;; set frame transparency and maximize frame by default
(set-frame-parameter (selected-frame) 'alpha '(100 . 100))
(add-to-list 'default-frame-alist '(alpha . (100 . 100)))
(set-frame-parameter (selected-frame) 'fullscreen 'maximized)
(add-to-list 'default-frame-alist '(fullscreen . maximized))

;; set cursor style to filled bar
(customize-set-variable 'cursor-type 'box)

;; no splash screen
(customize-set-variable 'inhibit-startup-screen t)

;; Settings that depend on a graphical frame.  A daemon has no such
;; frame while it starts, so they are (re)applied to each new frame.
(defun ff/run-for-each-frame (fn)
  "Call FN now and, in a daemon, also for every new client frame."
  (funcall fn)
  (when (daemonp)
    (add-hook 'server-after-make-frame-hook fn)))

;; I want the current user name, the emacs version and the name of the
;; file I'm editing to be displayed in the title-bar.
(setq frame-title-format
      (list (getenv "USER") "@Emacs " emacs-version ": "
            '(buffer-file-name "%f" (dired-directory dired-directory "%b"))))

;; -------------------------------------------------------------------
;; Profile emacs startup
(add-hook 'emacs-startup-hook
          (lambda ()
            (message "*** Emacs loaded in %s with %d garbage collections."
                     (format "%.2f seconds"
                             (float-time
                              (time-subtract after-init-time before-init-time)))
                     gcs-done)))

;; NOTE: The first time you load your configuration on a new machine,
;; you’ll need to run `M-x nerd-icons-install-fonts` so that mode
;; line icons display correctly.
(use-package nerd-icons
  :if (or (daemonp) (display-graphic-p))
  :custom
  (nerd-icons-font-family "Symbols Nerd Font Mono")
  :config
  ;; For some reason, the scheme icons do not work and slow down Emacs
  ;; significantly. Hence, I just use the Emacs icons here for common
  ;; lisp files.
  (add-to-list 'nerd-icons-extension-icon-alist '("lisp" nerd-icons-sucicon "nf-custom-emacs" :face nerd-icons-purple)))

(use-package nerd-icons-dired
  :if (or (daemonp) (display-graphic-p))
  :hook
  (dired-mode . nerd-icons-dired-mode))

(use-package nerd-icons-completion
  :if (or (daemonp) (display-graphic-p))
  :after marginalia
  :hook (marginalia-mode . nerd-icons-completion-marginalia-setup))

(use-package nerd-icons-corfu
  :if (or (daemonp) (display-graphic-p))
  :after corfu
  :init
  (add-to-list 'corfu-margin-formatters #'nerd-icons-corfu-formatter))

(use-package nerd-icons-ibuffer
  :hook (ibuffer-mode . nerd-icons-ibuffer-mode))

;; -------------------------------------------------------------
;; present a nice dashboard on startup
(use-package grid
  :straight (:host github :repo "ichernyshovvv/grid.el"))

(use-package enlight
  ;; The splashscreen does not look good in terminals or on small
  ;; displays, hence, I disable it there (see `ff/enlight-frame-p')
  :straight (:host github :repo "ichernyshovvv/enlight")
  :after grid
  :preface
  (defun ff/enlight-frame-p ()
    "Non-nil if the selected frame should show the dashboard."
    (and (display-graphic-p) (not (ff/is-mobile))))
  (defun ff/initial-buffer ()
    "Return the dashboard, or *scratch* in terminals and on small screens.
Startup warnings may be shown in a selected side window (popper).
Select the main window first, so the returned buffer does not replace
them."
    (let ((main (window-main-window)))
      (when (window-live-p main)
        (select-window main)))
    (if (ff/enlight-frame-p)
        (enlight)
      (get-scratch-buffer-create)))
  (defun ff/hide-enlight-unless-gui ()
    "Replace the dashboard with *scratch* in a new unsuitable client frame."
    (unless (ff/enlight-frame-p)
      (dolist (window (window-list nil 'no-minibuf))
        (when (with-current-buffer (window-buffer window)
                (derived-mode-p 'enlight-mode))
          (set-window-buffer window (get-scratch-buffer-create))))))
  (defface ff/enlight-yellow-bold
    '((t (:foreground "#cabf00" :bold t)))
    "Yellow bold face")
  (defface ff/enlight-magenta-bold
    '((t (:foreground "#a9a1e1" :bold t)))
    "Magenta bold face")

  (defvar ff/enlight-emacs
    (propertize
     "         @@@@@@@
          @##*+++++++++###@
       @##+++++++++++++++++##@
     @#+++++++++++++    ++++++%@
    ##++++++++++++++++    +++++%%
   #++++++++              +++++++%
  #+++++++       +++++++++++++++*%%
 @#+++++++++   .++++++++++++++****%@
 #++++++++++++     ++++++++********%
 #+++++++++++++=       ++**********%
 #++++++++         +++*************%
 #++++++       +++++***************%
 @#++++      ++++*****************%@
  #++++++       ******************%
   #++++++++*               *****%
    %*++++**********     ******%%
     @%******.-***************%@
       @%******************%%@
          @%%***********%%@
               @@@@@@@              "
     'face 'ff/enlight-magenta-bold))

  (defun ff/enlight-menu-creator (entries fun)
    "Creates a menu of projects if available.
ENTRIES-LIST: list of entries that contains (name, path, shortcut), all as strings
FUN: function to be called on the entry's path"
    (delq nil
          (mapcar (lambda (entry)
                    (if (stringp entry)
                        entry
                      (let ((name (car entry))
                            (path (car (cdr entry)))
                            (shortcut (car (cdr (cdr entry)))))
                        (when (file-exists-p path)
                          `(,name (,fun ,path) ,shortcut)))))
                  entries)))
  :custom
  (initial-buffer-choice #'ff/initial-buffer)
  (enlight-content
   (concat
    (grid-make-box `(
                     :content ,ff/enlight-emacs
                     :align center
                     :width 80))
    (grid-make-box `(
                     :content ,(concat
                                "\n\n\n"
                                (enlight-menu
                                 `(("Org"
                                    ("Org-Agenda (dashboard)" (org-agenda nil "d") "A"))
                                   ,(ff/enlight-menu-creator
                                     '("Projects"
                                       ("Dotfiles" "~/workspace/dotfiles" "d")
                                       ("Org" "~/workspace/org" "o")
                                       ("Org (personal)" "~/workspace/org_personal" "p")
                                       ("AOS" "~/workspace/aos" "a"))
                                     #'ff/project-switch-project)
                                   ,(ff/enlight-menu-creator
                                     '("Folders"
                                       ("Home" "~" "h")
                                       ("Workspace" "~/workspace" "w")
                                       ("Downloads" "~/Downloads" "D"))
                                     #'dired))))
                     :align center
                     :width 80))))
  :config
  (add-hook 'server-after-make-frame-hook #'ff/hide-enlight-unless-gui))

;; -------------------------------------------------------------------
;; Doom Color themes
(use-package doom-themes
  :custom
  (doom-themes-enable-bold t)    ; if nil, bold is universally disabled
  (doom-themes-enable-italic t) ; if nil, italics is universally disabled
  :config
  ;; Global settings (defaults)
  (load-theme 'doom-palenight t)
  ;; Fix circular face inheritance: Emacs defines gnus-group-news-low as
  ;; inheriting from gnus-group-news-low-empty, but doom-themes reverses
  ;; it, causing a cycle that breaks child frames (e.g. Corfu popups).
  ;; Must run immediately after load-theme, not deferred via eval-after-load,
  ;; because Corfu child frames trigger face-spec-recalc before gnus loads.
  (custom-theme-set-faces
   'doom-palenight
   '(gnus-group-news-low-empty ((t (:inherit nil)))))
  ;; Add frame borders and window dividers
  (modify-all-frames-parameters
   '((right-divider-width . 0)
     (internal-border-width . 0)))
  (defun ff/blend-dividers-and-fringe ()
    "Paint window dividers and the fringe with the default background."
    (when (display-graphic-p)
      (let ((background (face-attribute 'default :background)))
        (dolist (face '(window-divider
                        window-divider-first-pixel
                        window-divider-last-pixel))
          (face-spec-reset-face face)
          (set-face-foreground face background))
        (set-face-background 'fringe background))))
  (ff/run-for-each-frame #'ff/blend-dividers-and-fringe))

;; -------------------------------------------------------------------
;; Use doom modeline
(use-package doom-modeline
  :hook
  (after-init . doom-modeline-mode)
  :custom
  (doom-modeline-height 27)
  (doom-modeline-bar-width 6)
  (doom-modeline-modal-icon nil)
  (doom-modeline-lsp t)
  (doom-modeline-github nil)
  (doom-modeline-mu4e nil)
  (doom-modeline-irc nil)
  (doom-modeline-minor-modes nil)
  (doom-modeline-persp-name nil)
  (doom-modeline-display-default-persp-name nil)
  (doom-modeline-persp-icon nil)
  (doom-modeline-buffer-file-name-style 'file-name)
  (doom-modeline-buffer-modification-icon t)
  (doom-modeline-major-mode-icon t)
  (doom-modeline-buffer-encoding nil)
  (doom-modeline-vcs-max-length 48)
  (doom-modeline-time-analogue-clock t)
  (doom-modeline-enable-word-count nil)
  (doom-modeline-time-icon nil)
  (doom-modeline-workspace-name t)
  :config
  ;; Enable icons in the modeline (provided by nerd-icons).
  (customize-set-variable 'doom-modeline-icon t)
  ;; Show tab-bar tab name in magit's modeline (uses the `vcs' layout)
  ;; without re-listing every segment.
  (doom-modeline-add-segment 'workspace-name 'bar :after 'vcs))

;; show current time in mode line
(customize-set-variable 'display-time-default-load-average nil)
(customize-set-variable 'display-time-24hr-format t)
(display-time)

(use-package meeting-mode
  :straight (:host github :repo "estebanjtrabajos/meeting-mode")
  :custom
  (meeting-blink-count 1)
  (meeting-blink-interval nil))

;; -------------------------------------------------------------------
;; Define font size and methods to adjust it on the fly
(defun ff/font-available-p (font-name)
  "Determine whether FONT-NAME is installed."
  (find-font (font-spec :name font-name :weight 'normal :slant 'normal)))

(defun ff/setup-frame-font ()
  "Choose best available font."
  (let ((my-font "JetBrains Mono NL-12.5"))
    (when (and (display-graphic-p)
               (ff/font-available-p "JetBrains Mono NL"))
      (set-face-attribute 'default nil :font my-font :height 125)
      (add-to-list 'default-frame-alist `(font . ,my-font))
      (set-frame-font my-font nil t))))

(defun ff/setup-frame-font-unless-mobile ()
  "Call `ff/setup-frame-font' unless the screen is small."
  (when (not (ff/is-mobile))
    (ff/setup-frame-font)))

(ff/run-for-each-frame #'ff/setup-frame-font-unless-mobile)

;; Show number of lines in the left side of the buffer
(dolist (mode '(term-mode-hook
                vterm-mode-hook
                ghostel-mode-hook
                dired-mode-hook
                compilation-mode-hook
                pdf-view-mode-hook
                enlight-mode-hook
                agent-shell-mode-hook
                help-mode-hook))
  (add-hook mode (lambda () (display-line-numbers-mode 0))))

(add-hook 'proced-mode-hook (lambda () (visual-line-mode 0)))

;; Settings that depend on the screen size.  A daemon only learns the
;; screen size once a client frame exists, so they are (re)applied to
;; each new frame.
(defun ff/apply-screen-size-settings ()
  "Enable or disable settings depending on whether the screen is small."
  (let ((arg (if (ff/is-mobile) -1 1)))
    (global-display-line-numbers-mode arg)
    (global-visual-line-mode arg)
    (when (fboundp 'marginalia-mode)
      (marginalia-mode arg))))

(ff/run-for-each-frame #'ff/apply-screen-size-settings)

;; Don't use continuation character.
(setq-default fringe-indicator-alist (delq (assq 'continuation fringe-indicator-alist) fringe-indicator-alist))

;; Mispressing C-z or C-x C-z invokes `suspend-frame' (disable).
(keymap-global-unset "C-z")
(keymap-global-unset "C-x C-z")

;; show column numbers on the modeline
(column-number-mode 1)

(add-hook 'text-mode-hook #'visual-wrap-prefix-mode)
(add-hook 'prog-mode-hook #'visual-wrap-prefix-mode)

;; Proced
;; https://laurencewarne.github.io/emacs/programming/2022/12/26/exploring-proced.html

;; Add shortcut to copy PID from proced
(defun ff/proced-pid-at-point ()
  "Copy PID at point in proced."
  (interactive)
  (let ((pid (proced-pid-at-point)))
    (kill-new (format "%s" pid))
    (message "PID %s copied." pid)))

(with-eval-after-load 'proced
  (keymap-set proced-mode-map "c" #'ff/proced-pid-at-point)
  ;; alter the output format
  (add-to-list
   'proced-format-alist
   '(custom user pid ppid sess tree pcpu pmem rss start time state (args comm))))

;; set to t to make the buffer auto-update every 5 seconds
(customize-set-variable 'proced-auto-update-flag nil)
(customize-set-variable 'proced-auto-update-interval 5)

(customize-set-variable 'proced-format 'custom)

(customize-set-variable 'proced-goal-attribute nil)

;; enable coloring
(customize-set-variable 'proced-enable-color-flag t)

;; enable remote support via tramp
(customize-set-variable 'proced-show-remote-processes t)

(use-package proced-narrow
  :after proced
  :bind
  (:map proced-mode-map
        ("/" . proced-narrow)))

;; -------------------------------------------------------------
;; center the text for the corresponding modes; writing documentation
;; is easier with this setting.
(use-package olivetti
  ;; Do not waste screen space on small screens
  :preface
  (defun ff/olivetti-mode-unless-mobile ()
    "Enable `olivetti-mode' unless the screen is small."
    (unless (ff/is-mobile)
      (olivetti-mode 1)))
  :custom
  (olivetti-body-width 120)
  :hook
  (org-mode . ff/olivetti-mode-unless-mobile)
  (rst-mode . ff/olivetti-mode-unless-mobile)
  (markdown-ts-mode . ff/olivetti-mode-unless-mobile)
  (LaTeX-mode . ff/olivetti-mode-unless-mobile)
  :bind
  (:map olivetti-mode-map
        ("C-c }" . nil)
        ("C-c {" . nil)))

;; -------------------------------------------------------------------
;; Render SVGs in image-mode on a light background that matches the
;; theme (transparent SVGs are hard to read on dark themes).
(defun ff/image-mode-svg-background ()
  "Background color for SVGs in `image-mode'."
  (or (and (fboundp 'doom-color) (doom-color 'fg))
      "white"))

(defun ff/image-mode-svg-add-background (orig-fn spec)
  "Add a theme-matching :background to SVG SPEC in `image-mode'."
  (let ((props (funcall orig-fn spec)))
    (if (eq (image-property spec :type) 'svg)
        (append props (list :background (ff/image-mode-svg-background)))
      props)))

(with-eval-after-load 'image-mode
  (advice-add 'image-transform-properties :around
              #'ff/image-mode-svg-add-background))

;; -----------------------------------------------------------------
;; TTY improvements (Emacs 31+): tooltips via child frames and prettier
;; special glyphs. Corfu popups automatically use real TTY child frames
;; when `(featurep 'tty-child-frames)' is non-nil.
(when (fboundp 'tty-tip-mode)
  (add-hook 'tty-setup-hook #'tty-tip-mode))

(when (fboundp 'prettify-special-glyphs-mode)
  (add-hook 'tty-setup-hook #'prettify-special-glyphs-mode))

(provide 'ff-setup-gui)

;;; ff-setup-gui.el ends here
