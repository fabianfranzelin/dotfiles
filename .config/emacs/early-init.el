;;; early-init.el --- Early initialization file before init.el is loaded -*- lexical-binding: t; -*-

;;; Commentary:
;; Check https://www.gnu.org/software/emacs/manual/html_node/emacs/Early-Init-File.html

;;; Code:

;; -------------------------------------------------------------------
;; Suppress file-name-handler-alist during init for faster file loading
(defvar ff/default-file-name-handler-alist file-name-handler-alist)
(setq file-name-handler-alist nil)
(add-hook 'emacs-startup-hook
          (lambda ()
            (setq file-name-handler-alist ff/default-file-name-handler-alist)))

;; -------------------------------------------------------------------
;; define path of local lisp packages that are part of the dotfiles
;; repo
(defvar emacs-config-home (expand-file-name ".config/emacs" (getenv "HOME"))
  "Location of the Emacs configuration.")
(defvar local-lisp-path (expand-file-name "lisp" emacs-config-home)
  "Load path for local Emacs configurations.")
(add-to-list 'load-path local-lisp-path)

;; -------------------------------------------------------------------
;; Disable package.el since we use straight.el
(customize-set-variable 'package-enable-at-startup nil)

;; -------------------------------------------------------------------
;; suppress warning Missing ‘lexical-binding’ cookie in since it
;; appears also for external packages
(with-eval-after-load 'bytecomp
  (add-to-list 'warning-suppress-types '(files missing-lexbind-cookie)))

;; -------------------------------------------------------------------
;;; Garbage collection
;; Disable GC during startup and use a large (but bounded) threshold
;; afterwards; LSP clients allocate a lot.
(defvar ff/gc-cons-threshold (* 64 1024 1024)
  "Value of `gc-cons-threshold' after startup.")
(setq gc-cons-threshold most-positive-fixnum)
(add-hook 'emacs-startup-hook
          (lambda () (setq gc-cons-threshold ff/gc-cons-threshold)))

;;; Emacs lisp source/compiled preference
;; Prefer loading the newest of .el and .elc files
(customize-set-variable 'load-prefer-newer t)

;; -------------------------------------------------------------------
;; Change my user Emacs directory to non-default location since it is
;; under version control
(setq user-emacs-directory (expand-file-name "~/.cache/emacs"))

;; -------------------------------------------------------------------
;; Opt into the Emacs 31.1 "User Lisp Directory" feature.
;; Files under ~/.config/emacs/user-lisp/ (symlinked from
;; dotfiles / dotfiles-work) are recursively added to `load-path',
;; byte-compiled and scraped for `;;;###autoload' cookies by Emacs
;; itself.  Must be set *after* `user-emacs-directory' is redirected
;; above, since the stock default of `user-lisp-directory' derives
;; from it.  See (info "(emacs) User Lisp Directory").
(setopt user-lisp-directory (expand-file-name "user-lisp" emacs-config-home))

;; put the package downloads into the user emacs directory
(customize-set-variable 'package-user-dir
                        (expand-file-name "elpa" user-emacs-directory))

;; -------------------------------------------------------------------
;; configure native compilation
(when (featurep 'native-compile)
  ;; Set the right directory to store the native compilation cache
  (when (boundp 'native-comp-eln-load-path)
    (add-to-list 'native-comp-eln-load-path (expand-file-name "var/eln-cache/" user-emacs-directory)))

  ;; Silence compiler warnings as they can be pretty disruptive
  (customize-set-variable 'native-comp-async-report-warnings-errors nil)
  ;; Make native compilation happens asynchronously
  (setq native-comp-jit-compilation t)
  ;; Disable native compilation when on battery power
  (customize-set-variable 'native-comp-async-on-battery-power nil))

;; store the eln-cache into the standard paths of the no-littering
;; package
(when (and (featurep 'native-compile) (fboundp 'startup-redirect-eln-cache))
  (startup-redirect-eln-cache
   (convert-standard-filename
    (expand-file-name  "var/eln-cache/" user-emacs-directory))))

;; -------------------------------------------------------------------
;;; UI configuration
;; Remove some unneeded UI elements (the user can turn back on anything they wish)
(setq inhibit-startup-message t)
(push '(tool-bar-lines . 0) default-frame-alist)
(push '(menu-bar-lines . 0) default-frame-alist)
(push '(vertical-scroll-bars) default-frame-alist)
(push '(mouse-color . "white") default-frame-alist)

;; Make the initial buffer load faster by setting its mode to fundamental-mode
(customize-set-variable 'initial-major-mode 'fundamental-mode)

;; Do not install straight's flycheck workaround
(customize-set-variable 'straight-fix-flycheck nil)

;; disable dbus warnings
(add-to-list 'warning-suppress-types '(emacs system-sleep))
(add-to-list 'warning-suppress-types '(straight))

;; Do not pop up the *Warnings* buffer during startup; warnings are
;; still logged there.  A daemon (Emacs 31+) would otherwise display
;; them in its first client frame, ignoring `warning-suppress-types'.
(defun ff/skip-warnings-display (&rest _)
  "Do not display the warnings buffer.")

(defun ff/restore-warnings-display ()
  "Display warnings again once the first command runs."
  (advice-remove 'warning--display-buffer #'ff/skip-warnings-display)
  (remove-hook 'pre-command-hook #'ff/restore-warnings-display))

(advice-add 'warning--display-buffer :override #'ff/skip-warnings-display)
(add-hook 'pre-command-hook #'ff/restore-warnings-display)

(provide 'early-init)
;;; early-init.el ends here
