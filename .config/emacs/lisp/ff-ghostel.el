;;; ff-ghostel --- Set up ghostel  -*- lexical-binding: t; -*-
;;; Commentary:
;;; Sets up the ghostel terminal emulator for Emacs, mirroring the
;;; vterm setup in ff-setup-vterm.el.  Directory tracking, prompt
;;; navigation and `ghostel_cmd' come from ghostel's own shell
;;; integration, which is injected into zsh automatically.

;;; Code:

(require 'ff-shell-loader)

(defun ff/ghostel-buffer-name-prefix ()
  "Create a prefix string for the name of a ghostel buffer."
  (cond ((bound-and-true-p persp-mode)
         (concat "*ghostel-" (persp-name (persp-curr))))
        ((fboundp 'tab-bar-mode)
         (let* ((current-tab (tab-bar--current-tab))
                (tab-index (tab-bar--current-tab-index))
                (explicit-name (alist-get 'explicit-name current-tab))
                (tab-name (if explicit-name (alist-get 'name current-tab) (+ 1 tab-index))))
           (format "*ghostel-|%s|" tab-name)))
        (t
         "*ghostel")))

(defun ff/ghostel-buffer-name (&optional postfix)
  "Create a defined buffer name for ghostel.

POSTFIX postfix string to append to ghostel buffer name"
  (let ((prefix (ff/ghostel-buffer-name-prefix)))
    (if postfix
        (format "%s-%s*" prefix postfix)
      (format "%s*" prefix))))

(defun ff/ghostel--create ()
  "Create a new ghostel terminal in the selected window."
  (require 'ghostel)
  (ghostel-create (ff/ghostel-buffer-name) '((display-buffer-same-window))))

(defun ff/start-ghostel-in-dir (dir)
  "Start a new ghostel in directory DIR."
  (interactive "DDirectory: ")
  (ff/make-windows-visible-with-prefix (ff/ghostel-buffer-name-prefix))
  (let ((default-directory (file-name-as-directory (expand-file-name dir))))
    (ff/ghostel--create)))

(defun ff/start-ghostel ()
  "Start Ghostel terminal emulator."
  (interactive)
  (ff/toggle-windows-with-prefix (ff/ghostel-buffer-name-prefix) '(ff/ghostel--create)))

(defun ff/open-ghostel-below ()
  "Opens new ghostel below of the current window."
  (interactive)
  (split-window-below)
  (balance-windows)
  (other-window 1)
  (ff/ghostel--create))

(defun ff/open-ghostel-right ()
  "Opens new ghostel right of the current window."
  (interactive)
  (split-window-right)
  (balance-windows)
  (other-window 1)
  (ff/ghostel--create))

(defun ff/show-all-ghostel-windows ()
  "Show all ghostel buffers."
  (interactive)
  (let* ((buffer-names (ff/load-buffers "*ghostel"))
         (visible-buffers (ff/load-visible-buffers buffer-names)))
    (cond ((> (length visible-buffers) 0)
           ;; close all windows
           (ff/close-windows visible-buffers))
          ((> (length buffer-names) 0)
           ;; make hidden windows visible
           (ff/open-windows buffer-names))
          (t
           (message "No running ghostel sessions.")))))

(defun ff/hide-all-ghostel-windows ()
  "Hide all ghostel buffers."
  (interactive)
  (let* ((buffer-names (ff/load-buffers "*ghostel"))
         (visible-buffers (ff/load-visible-buffers buffer-names)))
    (if (> (length visible-buffers) 0)
        ;; close all windows
        (ff/close-windows visible-buffers))))

(defun ff/ghostel-toggle-alignment ()
  "Toggle the alignment of the ghostel windows between vertical and horizontal."
  (interactive)
  (ff/start-ghostel)
  (ff/toggle-shell-vertical-alignment)
  (ff/start-ghostel))

(defun ff/ghostel--delete-windows (buffer _event)
  "Delete the windows that show BUFFER once its terminal has exited."
  (dolist (window (get-buffer-window-list buffer nil t))
    (ignore-errors (delete-window window))))

;; -------------------------------------------------------------------
;; Passwords

(defvar-local ff/ghostel--pass-filled-at nil
  "Time at which a sudo password from pass was last sent in this buffer.")

(defconst ff/ghostel--pass-retry-seconds 10
  "Seconds after an automatic pass fill in which pass is not used again.
A sudo prompt within that time means the stored password was rejected,
so the user is asked instead of failing the remaining sudo attempts.")

(defun ff/ghostel--sudo-password ()
  "Return the sudo password of the terminal's host from pass, or nil.
The host is the remote host of a Tramp `default-directory', so the
local password is never sent to another machine."
  (let ((entry (format "passwords/sudo@%s"
                       (or (file-remote-p default-directory 'host)
                           (system-name)))))
    (or (auth-source-pass-get 'secret entry)
        (progn (message "No password found under %s" entry) nil))))

(defun ff/ghostel-pass-password-source (row)
  "Return the sudo password from pass if ROW is a sudo password prompt.
Meant for `ghostel-password-prompt-functions'.  Return nil to fall
back to `read-passwd' for other prompts, for missing pass entries and
for a retry right after the stored password was sent."
  (when (and row
             (string-match-p "\\`\\[sudo[]:]" row)
             (not (and ff/ghostel--pass-filled-at
                       (< (- (float-time) ff/ghostel--pass-filled-at)
                          ff/ghostel--pass-retry-seconds))))
    (when-let* ((pwd (ff/ghostel--sudo-password)))
      (setq ff/ghostel--pass-filled-at (float-time))
      (message "Sending password to %s" (buffer-name))
      pwd)))

(defun ff/ghostel-send-password ()
  "Use Emacs prompt to enter password for ghostel.

Ghostel detects password prompts on its own, see
`ff/ghostel-pass-password-source'.  This command is the manual
fallback, e.g. after the automatic prompt was cancelled."
  (interactive)
  (when (derived-mode-p 'ghostel-mode)
    (let* ((last-shell-command (ff/read-last-command-from-shell-history))
           (pwd (if (or (string-match ".*sudo.*" last-shell-command)
                        (string-match "init" last-shell-command)
                        (string-match ".*configure -i.*" last-shell-command)
                        (string-match ".*configure --install.*" last-shell-command))
                    (ff/ghostel--sudo-password)
                  (read-passwd "Enter password: "))))
      (when pwd
        (let ((wire (concat pwd "\r")))
          (unwind-protect (ghostel-send-string wire t)
            (clear-string wire))))
      (clear-this-command-keys))))

;; -------------------------------------------------------------------
;; Compose the input in a separate buffer, as vterm-editor does for vterm

(defvar-local ff/ghostel-editor--source-buffer nil
  "The ghostel buffer where the edited text will be sent.")

(defvar ff/ghostel-editor-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c C-c") #'ff/ghostel-editor-finish)
    (define-key map (kbd "C-c C-k") #'ff/ghostel-editor-abort)
    map)
  "Keymap for `ff/ghostel-editor-mode'.")

(define-minor-mode ff/ghostel-editor-mode
  "Minor mode active in the ghostel editor buffer.
\\{ff/ghostel-editor-mode-map}"
  :lighter " Ghostel-Ed"
  :keymap ff/ghostel-editor-mode-map)

(defun ff/ghostel-editor-open ()
  "Open a temporary buffer to compose text for the current ghostel."
  (interactive)
  (unless (derived-mode-p 'ghostel-mode)
    (user-error "Not in a ghostel buffer"))
  (let ((source (current-buffer))
        (buf (get-buffer-create "*ghostel-editor*")))
    (with-current-buffer buf
      (erase-buffer)
      (text-mode)
      (ff/ghostel-editor-mode 1)
      (setq ff/ghostel-editor--source-buffer source)
      (setq header-line-format
            (substitute-command-keys
             "Edit, then \\[ff/ghostel-editor-finish] to send or \\[ff/ghostel-editor-abort] to cancel")))
    (pop-to-buffer buf)))

(defun ff/ghostel-editor-finish ()
  "Send the buffer content to the source ghostel and close the editor."
  (interactive)
  (let ((content (string-trim-right (buffer-string)))
        (source ff/ghostel-editor--source-buffer))
    (unless (buffer-live-p source)
      (user-error "Source ghostel buffer no longer exists"))
    (quit-window t)
    (with-current-buffer source
      (ghostel-paste-string content))))

(defun ff/ghostel-editor-abort ()
  "Close the editor buffer without sending anything to ghostel."
  (interactive)
  (quit-window t))

;; -------------------------------------------------------------------
(use-package ghostel
  :custom
  (ghostel-shell "/bin/zsh")
  ;; Ghostel limits the scrollback in bytes.  About 750 bytes per row
  ;; makes this match `vterm-max-scrollback' of 100000 rows.
  (ghostel-max-scrollback (* 72 1024 1024))
  ;; Like `vterm-always-compile-module', build the module locally with
  ;; Zig from install_emacs.  Zig cannot fetch the build dependencies
  ;; through the corporate proxy; use `ghostel-download-module' there.
  (ghostel-module-auto-install 'download)
  ;; Keep the module outside of the straight build directory, which
  ;; is recreated whenever the package is rebuilt.
  (ghostel-module-directory (no-littering-expand-var-file-name "ghostel/"))
  (ghostel-kill-buffer-on-exit t)
  ;; ghostel's defaults plus the global keys M-o (other-window), M-*
  ;; (popper), the M-s and M-g prefixes, and C-l as in vterm
  (ghostel-keymap-exceptions '("C-c" "C-x" "C-u" "C-h" "C-l" "C-\\"
                               "M-x" "M-:" "M-o" "M-*" "M-s" "M-g"))
  :custom-face
  ;; doom-palenight has no background color below truecolor, so on such
  ;; a tty `ansi-color-black' is empty and ghostel falls back to the
  ;; default foreground: ANSI black turns light grey.
  (ghostel-color-black ((((type tty) (min-colors 257)) :inherit ansi-color-black)
                        (((type tty)) :foreground "black" :background "black")
                        (t :inherit ansi-color-black)))
  :config
  (add-hook 'ghostel-exit-functions #'ff/ghostel--delete-windows)
  (add-hook 'ghostel-password-prompt-functions #'ff/ghostel-pass-password-source)
  :bind
  (:map global-map
        ("C-x m" . ff/start-ghostel)
        ;; ghostel already binds C-q, C-y, M-y and C-c C-t like the
        ;; vterm setup, and passes M-: through to Emacs.
        :map ghostel-mode-map
        ("C-l" . ghostel-clear)
        ("C-x 2" . ff/open-ghostel-below)
        ("C-x 3" . ff/open-ghostel-right)
        ("C-c C-o" . ff/ghostel-editor-open)
        ("C-c t" . ff/ghostel-toggle-alignment)
        :map ghostel-semi-char-mode-map
        ("C-M-p" . ff/ghostel-send-password)))

(provide 'ff-ghostel)

;;; ff-ghostel.el ends here
