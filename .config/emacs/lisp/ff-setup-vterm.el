;;; ff-setup-vterm --- Set up vterm  -*- lexical-binding: t; -*-
;;; Commentary:
;;; Sets up vterm config for Emacs.  Note that the features listed
;;; here, require a shell integration that is done in vterm.sh in the
;;; same repository.

;;; Code:

(require 'ff-shell-loader)

(defun ff/vterm-buffer-name-prefix ()
  "Create a prefix string for the name of a vterm buffer."
  (cond ((bound-and-true-p persp-mode)
         (concat "*vterm-" (persp-name (persp-curr))))
        ((fboundp 'tab-bar-mode)
         (let* ((current-tab (tab-bar--current-tab))
                (tab-index (tab-bar--current-tab-index))
                (explicit-name (alist-get 'explicit-name current-tab))
                (tab-name (if explicit-name (alist-get 'name current-tab) (+ 1 tab-index))))
           (format "*vterm-|%s|" tab-name)))
        (t
         "*vterm")))

(defun ff/vterm-buffer-name (&optional postfix)
  "Create a defined buffer name for vterm.

POSTFIX postfix string to append to vterm buffer name"
  (let ((prefix (ff/vterm-buffer-name-prefix)))
    (if postfix
        (format "%s-%s*" prefix postfix)
      (format "%s*" prefix))))

(defun ff/start-vterm-in-dir (dir)
  "Start a new vterm in directory DIR."
  (interactive "DDirectory: ")
  (ff/make-windows-visible-with-prefix (ff/vterm-buffer-name-prefix))
  (let ((default-directory (file-name-as-directory (expand-file-name dir))))
    (vterm (ff/vterm-buffer-name))))

(defun ff/start-vterm ()
  "Start Vterm terminal emulator."
  (interactive)
  (ff/toggle-windows-with-prefix (ff/vterm-buffer-name-prefix) '(vterm (ff/vterm-buffer-name))))

(defun ff/open-vterm-below ()
  "Opens new v-term below of the current window."
  (interactive)
  (split-window-below)
  (balance-windows)
  (other-window 1)
  (vterm (ff/vterm-buffer-name)))

(defun ff/open-vterm-right ()
  "Opens new v-term right of the current window."
  (interactive)
  (split-window-right)
  (balance-windows)
  (other-window 1)
  (vterm (ff/vterm-buffer-name)))

(defun ff/create-shell-buffer (_file-name buffer-name misc)
  "Create Shell buffer.

_FILE-NAME is nil.
BUFFER-NAME nil
MISC is the value returned by `ff/save-shell-buffer'."
  ;; create a vterm buffer in directory MISC
  (ff/start-vterm-in-dir misc))

(defun ff/show-all-vterm-windows ()
  "Show all vterm buffers."
  (interactive)
  (let* ((buffer-names (ff/load-buffers "*vterm"))
         (visible-buffers (ff/load-visible-buffers buffer-names)))
    (cond ((> (length visible-buffers) 0)
           ;; close all windows
           (ff/close-windows visible-buffers))
          ((> (length buffer-names) 0)
           ;; make hidden windows visible
           (ff/open-windows buffer-names))
          (t
           (message "No running vterm sessions.")))))

(defun ff/hide-all-vterm-windows ()
  "Hide all vterm buffers."
  (interactive)
  (let* ((buffer-names (ff/load-buffers "*vterm"))
         (visible-buffers (ff/load-visible-buffers buffer-names)))
    (if (> (length visible-buffers) 0)
        ;; close all windows
        (ff/close-windows visible-buffers))))

(defun ff/read-last-command-from-shell-history ()
  "Read the last command that is listed in the shell's history file."
  (let* ((file-content (with-temp-buffer
                         (insert-file-contents (or (getenv "HISTFILE")
                                                   (expand-file-name "~/.zsh_history")))
                         (buffer-string)))
         (lines (split-string file-content "\n"))
         (second-last-line (car (last lines 2))))
    second-last-line))

(defun ff/vterm-send-password ()
  "Use Emacs prompt to enter password for vterm.

This is required for a safe password input, see
https://github.com/akermu/emacs-libvterm/issues/518"
  (interactive)
  (when (derived-mode-p 'vterm-mode)
    (let ((last-shell-command (ff/read-last-command-from-shell-history)))
      (cond ((or (string-match ".*sudo.*" last-shell-command)
                 (string-match "init" last-shell-command)
                 (string-match ".*configure -i.*" last-shell-command)
                 (string-match ".*configure --install.*" last-shell-command))
             (let* ((pwd-store-entry (format "passwords/sudo@%s" (system-name)))
                    (pwd (password-store-get pwd-store-entry)))
               (if pwd
                   (progn
                     (message "Sending password to %s" (buffer-name))
                     (vterm-send-string pwd))
                 (message "No password found under %s" pwd-store-entry))))
            (t
             (let ((pwd (read-passwd "Enter password: ")))
               (vterm-send-string pwd))))
      (vterm-send-C-j)
      (clear-this-command-keys))))

(defun ff/vterm-update-pwd (path)
  "Set `default-directory' to PATH reported by the shell.
In remote vterm buffers PATH is local to the remote host, so the
Tramp prefix of the current `default-directory' is prepended."
  (let ((dir (if (file-remote-p path)
                 path
               (concat (file-remote-p default-directory) path))))
    (when (file-directory-p dir)
      (setq default-directory dir))))

(defun ff/vterm-toggle-alignment ()
  "Toggle the alignment of the vterm windows between vertical and horizontal."
  (interactive)
  (ff/start-vterm)
  (ff/toggle-shell-vertical-alignment)
  (ff/start-vterm))

(use-package vterm
  :preface
  ;; ensure system packages
  (ff/ensure-apt-package "cmake" "cmake")
  (ff/ensure-apt-package "libtool-bin" "libtool")
  (ff/ensure-apt-package "zsh" "zsh")
  :custom
  (vterm-shell "/bin/zsh")
  (vterm-max-scrollback 100000)
  (vterm-always-compile-module t)
  (vterm-kill-buffer-on-exit t)
  :config
  (add-hook 'vterm-exit-functions (lambda(_ _) (kill-buffer-and-window)))
  (add-to-list 'vterm-keymap-exceptions "M-:")
  ;; this is required for directory tracking in zsh
  (add-to-list 'vterm-eval-cmds '("update-pwd" ff/vterm-update-pwd))
  :bind
  (:map global-map
        ("C-x j" . ff/start-vterm)
        :map vterm-mode-map
        ;; my own key bindings
        ;; Send LF (C-j) on RET instead of CR (C-m).
        ;; Many subprograms (sudo's getpass, apt's Y/n prompt, git's
        ;; y/N confirmations, ...) reconfigure the pty with -icrnl, so
        ;; the CR that `vterm-send-return' emits is never translated to
        ;; a newline and the prompt hangs (visible as a literal ⌃M).
        ;; LF works both there and in zsh's ZLE.  If a TUI truly needs
        ;; a raw CR, it can still be sent via `C-q C-m'.
        ;; See https://github.com/akermu/emacs-libvterm/issues/518
        ("<return>" . vterm-send-return)
        ("RET" . vterm-send-return)
        ("C-q" . vterm-send-next-key)
        ("C-y" . vterm-yank)
        ("C-x 2" . ff/open-vterm-below)
        ("C-x 3" . ff/open-vterm-right)
        ("C-M-p" . ff/vterm-send-password)
        ("C-c C-t" . vterm-copy-mode)
        ("M-y" . vterm-yank-pop)
        ("C-c t" . ff/vterm-toggle-alignment)))

(use-package vterm-editor
  :after vterm
  :bind (:map vterm-mode-map
              ("C-c C-o" . vterm-editor-open)))

(provide 'ff-setup-vterm)

;;; ff-setup-vterm.el ends here
