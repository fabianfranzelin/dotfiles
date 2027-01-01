;;; ff-core.el --- Setup all basic settings -*- lexical-binding: t; -*-

;;; Commentary:
;; Configuration for basic settings

;;; Code:

;; -------------------------------------------------------------------
(customize-set-variable 'user-full-name "Fabian Franzelin")
(customize-set-variable 'user-mail-address "fabian.franzelin@gmail.com")
(customize-set-variable 'inhibit-startup-echo-area-message (getenv "USER"))

;; Directories with my own content.  Elisp in there may be expanded
;; by flymake (`trusted-content') and org-babel blocks may be
;; evaluated without confirmation.  Third-party repositories cloned
;; into ~/workspace are deliberately not trusted.
(defvar ff/trusted-directories
  (mapcar (lambda (dir) (file-name-as-directory (expand-file-name dir)))
          (list emacs-config-home
                "~/workspace/dotfiles/"
                "~/workspace/dotfiles-work/"
                "~/workspace/org/"
                "~/workspace/org_personal/"))
  "Directories whose content is trusted.")

(defun ff/trusted-file-p (file)
  "Return non-nil when FILE lies within `ff/trusted-directories'."
  (when file
    (let ((file (file-truename (expand-file-name file))))
      (seq-some (lambda (dir) (file-in-directory-p file (file-truename dir)))
                ff/trusted-directories))))

(setopt trusted-content ff/trusted-directories)

;; -------------------------------------------------------------------
;; Daemon settings
;; -------------------------------------------------------------------
(require 'server)
(unless (server-running-p)
  (server-start))

;; -------------------------------------------------------------------
;; Package Management - straight.el
(require 'ff-straight)

;; -------------------------------------------------------------------
;; Before we do anything, set up the no littering package
(use-package no-littering
  :demand t
  :custom
  (custom-file (no-littering-expand-etc-file-name "custom.el"))
  :config
  ;; setup a new custom file and load it
  (load custom-file t)
  ;; this sets the path right for undo-tree, auto-save and backup files
  (no-littering-theme-backups))

;; -------------------------------------------------------------------
;; Run shell commands as root
;; -------------------------------------------------------------------
(require 'compile)
(require 'subr-x)

;; always use a new buffer for `async-shell-command' (M-&) when one is busy
(setq async-shell-command-buffer 'new-buffer)

(defvar auth-source-pass-filename)

(defun ff/--sudo-password ()
  "Return the sudo password from the password store, or prompt for it.
The entry is looked up under passwords/sudo@`system-name'."
  (require 'auth-source-pass)
  (let* ((entry (format "passwords/sudo@%s" (system-name)))
         (file (expand-file-name (concat entry ".gpg") auth-source-pass-filename))
         (pwd (when (file-exists-p file)
                (ignore-errors (auth-source-pass-get 'secret entry)))))
    (if (and (stringp pwd) (not (string-empty-p pwd)))
        pwd
      (read-passwd (format "[sudo] password for %s: " user-login-name)))))

(defun ff/--compile-command (command &optional prefix stdin)
  "Run shell COMMAND asynchronously in a fresh, non-interactive compilation buffer.

PREFIX: buffer name prefix, defaults to \"install\"; the buffer is
named *PREFIX: COMMAND* (uniquified, one buffer per run).
STDIN: optional string sent to the process before closing its stdin.

The process uses a pipe (no pty), so STDIN is never echoed into the
buffer.  Stdin is always closed afterwards, so commands that prompt
get EOF instead of hanging.  Returns the compilation buffer."
  (let* ((name (generate-new-buffer-name
                (format "*%s: %s*" (or prefix "install") command)))
         (process-connection-type nil)
         (compilation-disable-input nil)
         (buf (compilation-start command 'compilation-mode
                                 (lambda (_mode) name)))
         (proc (get-buffer-process buf)))
    (when (process-live-p proc)
      (when stdin
        (process-send-string proc stdin))
      (ignore-errors (process-send-eof proc)))
    buf))

(defun ff/--async-sudo-shell-command (command &optional directory)
  "Run COMMAND asynchronously as root via sudo, without TRAMP.

The output is shown in a dedicated compilation buffer.  When Emacs
already runs as root, COMMAND is executed directly.  When sudo does
not need a password (cached credentials or NOPASSWD), no password is
sent.  Otherwise the password is taken from the password store or
prompted for, and fed to sudo via stdin.

DIRECTORY: working directory, defaults to `default-directory'."
  (let ((default-directory (or directory default-directory)))
    (cond
     ((zerop (user-uid))
      (ff/--compile-command command "sudo"))
     ((not (executable-find "sudo"))
      (user-error "Command `sudo' not found; cannot run: %s" command))
     ((zerop (call-process "sudo" nil nil nil "-n" "true"))
      (ff/--compile-command
       (format "sudo -n sh -c %s" (shell-quote-argument command))
       "sudo"))
     (t
      (ff/--compile-command
       (format "sudo -S -p '' sh -c %s" (shell-quote-argument command))
       "sudo"
       (concat (ff/--sudo-password) "\n"))))))

(defun ff/is-mobile ()
  "Define small screen sizes as mobile.
A daemon has no real display before the first client frame exists, so
it is treated as a large screen."
  (and (not (and (daemonp) (eq (selected-frame) terminal-frame)))
       (< (display-pixel-width) 750)
       (< (display-pixel-height) 500)))

;; enables local variables per default
(customize-set-variable 'enable-local-variables t)
;; dir-local variables will be applied to remote files.
(customize-set-variable 'enable-remote-dir-locals t)

;; don't warn for following symlinked files
(customize-set-variable 'vc-follow-symlinks t)

;; disable lockfiles
(customize-set-variable 'create-lockfiles nil)

;; revert buffers when the underlying file has changed
(global-auto-revert-mode 1)

;; use short answers for yes-or-no prompts
(setopt use-short-answers t)

;; ignore bell function
(customize-set-variable 'ring-bell-function 'ignore)

;; let me confirm Emacs before killing it
(customize-set-variable 'confirm-kill-emacs 'yes-or-no-p)

(defun ff/ask-before-closing-frame ()
  "Close only if y was pressed."
  (interactive)
  (if (y-or-n-p (format "Are you sure you want to close this frame? "))
      (server-save-buffers-kill-terminal nil)
    (message "Canceled frame close")))

(when (daemonp)
  (keymap-global-set "C-x C-c" 'ff/ask-before-closing-frame))

;; Support wheel mouse scrolling
(mouse-wheel-mode t)
(customize-set-variable 'xterm-mouse-mode nil)  ;; opt-out

;; Right-click context menus; `vertico-multiform-mode' adds one to the
;; minibuffer to switch display modes.
(context-menu-mode t)

;; enable recentf-mode but ignore files that where opened with docker
;; tramp and ssh
(recentf-mode t)
(add-to-list 'recentf-exclude "^/\\(ssh\\|scp\\|rsync\\|docker\\):")
;; make sure that recentf is not littering emacs user home
(add-to-list 'recentf-exclude no-littering-var-directory)
(add-to-list 'recentf-exclude no-littering-etc-directory)

;; set unicode encoding
(prefer-coding-system 'utf-8)
(set-default-coding-systems 'utf-8)
(set-terminal-coding-system 'utf-8)

;; Iterate through CamelCase
(global-subword-mode t)

;; enable smooth scrolling mode
(pixel-scroll-precision-mode t)

;; highlight the marked region (C-SPC) and use commands (like
;; latex-environment) on current region.
(transient-mark-mode t) ;; C-SPC - for selection
;; for highlighting rectangles, use the (rectangle-mark-mode).
;; C-x SPC - for selection; C-x SPC C-t for inserting stuff

;; Indentation: use only spaces, no tabs
(setq-default indent-tabs-mode nil)

;; enable auto pair mode globally
(electric-pair-mode t)
;; RET inserts a plain newline; C-j (`newline-and-indent') indents
(electric-indent-mode -1)

(add-hook 'org-mode-hook (lambda () (electric-pair-local-mode 0)))

;; save cursor position in files even when buffers are killed
(save-place-mode t)

;; Create backup files in cache
(customize-set-variable 'backup-directory-alist `(("." . ,(expand-file-name "saves" no-littering-var-directory))))
(customize-set-variable 'backup-by-copying nil)
(customize-set-variable 'delete-old-versions t)
(customize-set-variable 'kept-new-versions 6)
(customize-set-variable 'kept-old-versions 2)
(customize-set-variable 'version-control t)

(defun ff/sudo-shell-command (command)
  "Run COMMAND asynchronously as root via sudo.

COMMAND: command to be executed"
  (interactive "MShell command (sudo): ")
  (ff/--async-sudo-shell-command command "/"))

;; add newline with C-n when at end of buffer.
(customize-set-variable 'next-line-add-newlines nil)

;; -------------------------------------------------------------------
;; Global key bindings
;; -------------------------------------------------------------------

;; the menu key shall trigger alt-x explicitly
(keymap-global-set "<menu>" 'execute-extended-command)
(keymap-set context-menu-mode-map "<menu>" nil)

;; convenient setting to move between open buffers
(require 'repeat)
(repeat-mode 1)

;; Kill this buffer, instead of prompting for which one to kill
(defun ff/kill-buffer-current ()
  "Kill current buffer."
  (interactive)
  (kill-buffer (current-buffer)))

(defvar-keymap ff/kill-buffer-repeat-map
  :doc "Repeat map for killing buffers: C-x k k k ..."
  :repeat t
  "k" #'ff/kill-buffer-current)

(keymap-global-set "C-x k" #'ff/kill-buffer-current)

;; make ESC quit prompts
(keymap-global-set "<escape>" 'keyboard-escape-quit)

;; disable scroll lock mode permanently
(keymap-global-set "<Scroll_Lock>" #'ignore)

;; Window splitting
(defun ff/split-window-right ()
  "Split window right and move to the new window."
  (interactive)
  (split-window-right)
  (other-window 1))

(defun ff/split-window-below ()
  "Split window below and move to the new window."
  (interactive)
  (split-window-below)
  (other-window 1))

(defun ff/delete-window ()
  "Delete the selected window."
  (interactive)
  (delete-window))

(defvar-keymap ff/split-window-repeat-map
  :doc "Repeat map for splitting/deleting windows: C-x 2 3 0 ..."
  :repeat t
  "0" #'ff/delete-window
  "2" #'ff/split-window-below
  "3" #'ff/split-window-right)

(keymap-global-set "C-x 3" #'ff/split-window-right)
(keymap-global-set "C-x 2" #'ff/split-window-below)
(keymap-global-set "C-x 0" #'ff/delete-window)

;; window movement
(defvar-keymap ff/window-key-map
  :doc "Bindings for managing windows, configured to be repeatable."
  :repeat t
  "h" #'split-window-horizontally
  "v" #'split-window-vertically
  "b" #'windmove-swap-states-left
  "f" #'windmove-swap-states-right
  "n" #'windmove-swap-states-down
  "p" #'windmove-swap-states-up)

(keymap-global-set "C-q" ff/window-key-map)

;; make the tab history navigation repeatable: C-c p p p / C-c n n n
(tab-bar-history-mode 1)
(setq tab-bar-history-limit 100)

(defvar-keymap ff/tab-bar-history-repeat-map
  :doc "Repeat map for navigating the window configuration history."
  :repeat t
  "p" #'tab-bar-history-back
  "n" #'tab-bar-history-forward)

(keymap-global-set "C-c p" #'tab-bar-history-back)
(keymap-global-set "C-c n" #'tab-bar-history-forward)

;; highlight current line
(keymap-global-set "C-c h" 'global-hl-line-mode)

;; newline and indent
(keymap-global-set "C-j" 'newline-and-indent)

;; let firefox be the default browser
(customize-set-variable 'browse-url-browser-function 'browse-url-firefox)

;; cycle through windows within the same frame
(keymap-global-set "M-o" 'other-window)

;; enable view-mode per default in read-only buffers
(customize-set-variable 'view-read-only t)

;; use single keys for navigating in read-only buffers
(with-eval-after-load 'view
  (keymap-set view-mode-map "n" #'next-line)
  (keymap-set view-mode-map "p" #'previous-line)
  (keymap-set view-mode-map "f" #'forward-char)
  (keymap-set view-mode-map "b" #'backward-char)
  (keymap-set view-mode-map "a" #'beginning-of-visual-line)
  (keymap-set view-mode-map "e" #'end-of-visual-line)
  (keymap-set view-mode-map "l" #'recenter-top-bottom)
  (keymap-set view-mode-map "k" #'ff/kill-buffer-current)
  (keymap-set view-mode-map "q" #'View-exit))

(keymap-global-set "C-c v" 'view-mode)

;; -------------------------------------------------------------
;; Core packages
;; -------------------------------------------------------------

;; make sure that the path environment from shell is available.
;; Starting an interactive login shell takes about a second, hence the
;; imported environment is cached: Emacs starts with the cached values
;; and refreshes them in the background.
(defvar ff/shell-env-cache-file
  (no-littering-expand-var-file-name "shell-env.eld")
  "File caching the environment imported from the login shell.")

(defvar ff/--initial-process-environment process-environment
  "Environment Emacs was started with, before importing the shell's.")

(defun ff/--shell-env-apply (env)
  "Set the environment variables of the alist ENV."
  (dolist (pair env)
    (when (cdr pair)
      (exec-path-from-shell-setenv (car pair) (cdr pair)))))

(defun ff/--shell-env-save (env)
  "Store the environment alist ENV in `ff/shell-env-cache-file'."
  (with-temp-file ff/shell-env-cache-file
    (prin1 env (current-buffer))))

(defun ff/--shell-env-read ()
  "Return the cached environment alist, or nil."
  (when (file-readable-p ff/shell-env-cache-file)
    (ignore-errors
      (with-temp-buffer
        (insert-file-contents ff/shell-env-cache-file)
        (read (current-buffer))))))

(defun ff/--shell-env-parse (buffer names)
  "Return the alist of NAMES and values printed into BUFFER."
  (with-current-buffer buffer
    (goto-char (point-min))
    (when (search-forward "__RESULT\0" nil t)
      (let ((values (split-string (buffer-substring (point) (point-max)) "\0")))
        (when (>= (length values) (length names))
          (seq-mapn (lambda (name value)
                      (cons name (unless (string-empty-p value) value)))
                    names values))))))

(defun ff/shell-env-refresh (&optional sync)
  "Import the environment from the login shell and update the cache.
Runs the shell asynchronously unless SYNC is non-nil."
  (interactive)
  (let ((process-environment ff/--initial-process-environment)
        (names exec-path-from-shell-variables))
    (if sync
        (let ((env (exec-path-from-shell-getenvs names)))
          (ff/--shell-env-apply env)
          (ff/--shell-env-save env))
      (let ((command (format "printf '__RESULT%s\\000' %s"
                             (mapconcat (lambda (_) "\\000%s") names "")
                             (mapconcat (lambda (name) (format "\"${%s-}\"" name))
                                        names " "))))
        (make-process
         :name "ff-shell-env"
         :buffer (generate-new-buffer " *ff-shell-env*")
         :command (append (list (or (getenv "SHELL") shell-file-name))
                          exec-path-from-shell-arguments
                          (list "-c" command))
         :connection-type 'pipe
         :noquery t
         :sentinel (lambda (process _event)
                     (unless (process-live-p process)
                       (let ((buffer (process-buffer process)))
                         (when-let* (((zerop (process-exit-status process)))
                                     (env (ff/--shell-env-parse buffer names)))
                           (ff/--shell-env-apply env)
                           (ff/--shell-env-save env))
                         (kill-buffer buffer)))))))))

(use-package exec-path-from-shell
  :unless (string-equal system-type "windows-nt")
  :demand t
  :custom
  (exec-path-from-shell-variables '("PATH"
                                    "MANPATH"
                                    "SSH_AUTH_SOCK"
                                    "HTTP_PROXY"
                                    "HTTPS_PROXY"
                                    "NO_PROXY"
                                    "no_proxy"
                                    "BROWSER"
                                    "HISTFILE"
                                    "PASSWORD_STORE_DIR"))
  :config
  (if-let* ((env (ff/--shell-env-read)))
      (progn
        (ff/--shell-env-apply env)
        (run-with-idle-timer 3 nil #'ff/shell-env-refresh))
    (ff/shell-env-refresh t)))

;; -------------------------------------------------------------------
;; Proxy management
;; -------------------------------------------------------------------
(defvar ff/--proxy-env-backup nil
  "Alist storing the original proxy environment variable values.")

(defun ff/--proxy-save-values ()
  "Save current proxy environment variables if not already saved."
  (unless ff/--proxy-env-backup
    (setq ff/--proxy-env-backup
          (mapcar (lambda (var) (cons var (getenv var)))
                  '("HTTP_PROXY" "HTTPS_PROXY" "NO_PROXY" "no_proxy"
                    "http_proxy" "https_proxy" "ftp_proxy" "FTP_PROXY")))))

(defun ff/--proxy-build-url-proxy-services ()
  "Build `url-proxy-services' from the current HTTP_PROXY and HTTPS_PROXY env vars."
  (let ((http (getenv "HTTP_PROXY"))
        (https (getenv "HTTPS_PROXY"))
        (no-proxy (getenv "NO_PROXY"))
        result)
    (when http
      (let ((host-port (replace-regexp-in-string "^https?://" "" http)))
        (push (cons "http" host-port) result)))
    (when https
      (let ((host-port (replace-regexp-in-string "^https?://" "" https)))
        (push (cons "https" host-port) result)))
    (when no-proxy
      (push (cons "no_proxy" (replace-regexp-in-string "," " " no-proxy)) result))
    result))

(defun ff/--firefox-proxy-mode (mode)
  "Set the GNOME proxy MODE that Firefox follows.
MODE is \"auto\" (PAC) or \"none\" (direct).  Firefox must use system
proxy settings and run without proxy env vars (see install_firefox)."
  (when (executable-find "gsettings")
    (unless (zerop (call-process "gsettings" nil nil nil
                                 "set" "org.gnome.system.proxy" "mode" mode))
      (message "Could not set org.gnome.system.proxy mode to %s" mode))))

(defun ff/proxy-disable ()
  "Disable proxy for the running Emacs instance."
  (interactive)
  (ff/--proxy-save-values)
  (dolist (var '("HTTP_PROXY" "HTTPS_PROXY" "NO_PROXY" "no_proxy"
                 "http_proxy" "https_proxy" "ftp_proxy" "FTP_PROXY"))
    (setenv var nil))
  (setq url-proxy-services nil)
  (message "Proxy disabled."))

(defun ff/proxy-enable ()
  "Re-enable proxy for the running Emacs instance from saved values."
  (interactive)
  (unless ff/--proxy-env-backup
    (user-error "No saved proxy values found; proxy was never disabled"))
  (dolist (entry ff/--proxy-env-backup)
    (setenv (car entry) (cdr entry)))
  (setq url-proxy-services (ff/--proxy-build-url-proxy-services))
  (setq ff/--proxy-env-backup nil)
  (message "Proxy enabled: HTTP_PROXY=%s" (getenv "HTTP_PROXY")))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Let kill operate on the whole line when no region is selected
(use-package whole-line-or-region
  :hook
  (after-init . whole-line-or-region-global-mode))

;; volatile highlights - temporarily highlight changes from pasting
(use-package volatile-highlights
  :hook
  (after-init . volatile-highlights-mode))

;; -------------------------------------------------------------
;; Delete trailing white spaces only for lines that are touched. This
;; replaces the obvious, more intrusive, approach of
(use-package ws-butler
  :straight (:host github :repo "lewang/ws-butler" :branch "master")
  :hook
  (after-init . ws-butler-global-mode))

;; -------------------------------------------------------------
;; Better help
(use-package helpful
  :bind
  (:map global-map
        ("C-h f" . helpful-callable)
        ("C-h v" . helpful-variable)
        ("C-h k" . helpful-key)
        ("C-c d" . helpful-at-point)
        ("C-h F" . helpful-function)
        ("C-h C" . helpful-command)))

;; -------------------------------------------------------------
;; Show available keybindings
(use-package which-key
  :straight (:type built-in)
  :custom
  (which-key-idle-delay 1)
  :hook
  (after-init . which-key-mode))


;; -------------------------------------------------------------
;; Make buffer names unique
(use-package uniquify
  :straight (:type built-in)
  :custom
  (uniquify-buffer-name-style 'forward)
  (uniquify-dirname-transform 'project-uniquify-dirname-transform))

;; -------------------------------------------------------------------
;; Tramp
(customize-set-variable 'vc-handled-backends '(Git))

(use-package tramp
  :straight (:type built-in)
  :defer t
  :custom
  (tramp-terminal-type "dumb")
  ;; "ssh" is inline-only (base64 through the shell); "rsync" hands
  ;; files above `tramp-copy-size-limit' to the rsync binary
  (tramp-default-method "rsync")
  ;; connection sharing is configured in ~/.ssh/config
  (tramp-use-connection-share nil)
  (tramp-verbose 3)
  (tramp-auto-save-directory (expand-file-name "tramp/backups" no-littering-var-directory))
  (tramp-persistency-file-name (expand-file-name "tramp/persistency_data" no-littering-var-directory))
  ;; https://www.gnu.org/software/emacs/manual/html_node/tramp/Password-handling.html
  (ange-ftp-netrc-filename (expand-file-name "authinfo.gpg" (getenv "PASSWORD_STORE_DIR")))
  :config
  ;; make sure vc stuff is not making tramp slower
  (setq vc-ignore-dir-regexp (format "%s\\|%s"
                                     vc-ignore-dir-regexp
                                     tramp-file-name-regexp))
  (put 'temporary-file-directory 'standard-value '("/tmp"))
  ;; Use remote PATH on tramp
  (add-to-list 'tramp-remote-path 'tramp-own-remote-path)
  ;; run async remote processes (magit, eglot, compile) without the
  ;; Tramp shell layer
  (connection-local-set-profile-variables
   'ff/tramp-direct-async-process
   '((tramp-direct-async-process . t)))
  (dolist (method '("rsync" "scp" "ssh"))
    (connection-local-set-profiles
     `(:application tramp :protocol ,method)
     'ff/tramp-direct-async-process))
  (make-directory tramp-auto-save-directory t))

;; docker-tramp is part of Emacs 29 core
;; multihop example: /ssh:frf2lr@ws|docker:vscode@c8416d9f4da6:/

(defun ff/tramp-call-process-direct (protocol host user command &optional args)
  "Execute a remote COMMAND directly on HOST via TRAMP using PROTOCOL and return output.
USER specifies the remote user.  ARGS is a list of command arguments.

Example usage:
  (ff/tramp-call-process-direct \"ssh\" \"host\" \"user\" \"ls\" \\='(\"-l\" \"/tmp\"))"
  (let* ((tramp-program (format "/%s:%s@%s:/bin/%s" protocol user host command))
         (process-buffer (generate-new-buffer "*tramp-output*")))
    (message "Executing remote command: %s %S" tramp-program args)
    (with-current-buffer process-buffer
      (apply #'call-process tramp-program nil (current-buffer) nil args)
      (prog1 (buffer-string)
        (kill-buffer process-buffer)))))

;; -------------------------------------------------------------------
;; Transpose frame
;; -------------------------------------------------------------------
(use-package transpose-frame
  :bind
  (:map global-map
        ("C-c t" . transpose-frame)))

;; -------------------------------------------------------------------
;; Set up dired with async
;; -------------------------------------------------------------------
;; mainly required for dired-async
(use-package async
  :hook
  (after-init . dired-async-mode)
  :custom
  ;; Skip spawning a child Emacs for small files and same-device renames;
  ;; the process startup overhead far exceeds the actual operation time.
  (dired-async-skip-fast t))

(defun ff/kill-all-dired-buffers ()
  "Kill all open Dired buffers."
  (interactive)
  (let ((count 0))
    (dolist (buf (buffer-list))
      (when (eq (buffer-local-value 'major-mode buf) 'dired-mode)
        (kill-buffer buf)
        (setq count (1+ count))))
    (message "Killed %d Dired buffer(s)" count)))

;; rename buffer content: C-x C-q, (wdired) C-c C-c to apply and C-c
;; ESC to cancel copy path of file: 0 w in dired buffer
(use-package dired
  :straight (:type built-in)
  :custom
  ;; dired buffers are kept up to date by `auto-revert-mode' (see hook)
  (dired-auto-revert-buffer nil)
  (dired-dwim-target t)
  (dired-recursive-deletes 'always)
  (dired-recursive-copies 'always)
  (delete-by-moving-to-trash t)
  (dired-listing-switches "-agho --group-directories-first")
  (dired-hide-details-hide-symlink-targets nil)
  (dired-mouse-drag-files t)
  (dired-vc-rename-file t)
  (dired-movement-style 'cycle)
  (dired-filename-display-length 'window)
  :init
  (autoload 'dired-omit-mode "dired-x")
  :config
  (require 'dired-x)
  ;; `dired-vc-rename-file' uses `vc-rename-file' which fails when the
  ;; source and destination live in different VC roots (e.g. moving a
  ;; file between two different git repositories). Detect that case and
  ;; fall back to a plain filesystem rename.
  (defun ff/dired-rename-file-cross-vc (orig-fun file newname ok-if-already-exists)
    "Bypass `dired-vc-rename-file' when FILE and NEWNAME are in different VC roots."
    (let* ((src-root (ignore-errors
                       (vc-call-backend (vc-responsible-backend file t)
                                        'root file)))
           (dst-root (ignore-errors
                       (vc-call-backend (vc-responsible-backend
                                         (file-name-directory
                                          (expand-file-name newname)) t)
                                        'root (file-name-directory
                                               (expand-file-name newname))))))
      (if (and dired-vc-rename-file
               src-root dst-root
               (not (file-equal-p src-root dst-root)))
          (let ((dired-vc-rename-file nil))
            (funcall orig-fun file newname ok-if-already-exists))
        (funcall orig-fun file newname ok-if-already-exists))))
  (advice-add 'dired-rename-file :around #'ff/dired-rename-file-cross-vc)
  :hook
  (dired-mode . auto-revert-mode)
  (dired-mode . dired-hide-details-mode)
  (dired-mode . hl-line-mode)
  :bind
  (:map global-map
        ("C-x C-j" . dired-jump)
        :map dired-mode-map
        ("l" . dired-up-directory)
        ("TAB" . dired-find-file)))

(use-package diredfl
  :hook
  (dired-mode . diredfl-mode))

(use-package dired-hide-dotfiles
  :after dired
  :bind
  (:map dired-mode-map
        ("H" . dired-hide-dotfiles-mode)))

(use-package dired-rsync
  :after dired
  :bind (:map dired-mode-map
              ("r" . dired-rsync)))

(use-package dired-subtree
  :after dired
  :bind
  (:map dired-mode-map
        ("<backtab>" . dired-subtree-toggle)))

(use-package dired-git-info
  :after dired
  :init
  (with-eval-after-load 'dired-git-info
    ;; Disable `dired-hide-details-mode' when `dired-git-info-mode' is
    ;; activated, so that the git info is always visible.
    (advice-add 'dired-git-info-mode :around
                (lambda (orig-fn &rest args)
                  (cl-letf (((symbol-function 'dired-hide-details-mode)
                             (lambda (&rest _) nil)))
                    (apply orig-fn args)))))
  :bind
  (:map dired-mode-map
        (")" . dired-git-info-mode)))

(use-package dired-narrow
  :after dired
  :bind (:map dired-mode-map
              ("/" . dired-narrow)))

(use-package trashed
  :commands trashed
  :custom
  (trashed-action-confirmer 'y-or-n-p)
  (trashed-use-header-line t)
  (trashed-sort-key '("Date deleted" . t))
  (trashed-date-format "%Y-%m-%d %H:%M:%S"))

(defun ff/empty-trash ()
  "Empty the system trash asynchronously."
  (interactive)
  (when (yes-or-no-p "Permanently empty trash? ")
    (async-shell-command "gio trash --empty")))

(use-package dwim-shell-command
  :commands (dwim-shell-command dwim-shell-command-on-marked-files)
  :preface
  (defun ff/dwim-shell-commands-trash ()
    "Trash marked files asynchronously."
    (interactive)
    (let ((files (dired-get-marked-files)))
      (when (yes-or-no-p (format "Trash %d file(s)? " (length files)))
        (dwim-shell-command-on-marked-files
         "Trash" "gio trash '<<f>>'"
         :utils "gio"
         :silent-success t))))
  (defun ff/dwim-shell-commands-add-ssh-keys ()
    "Restart ssh agent and add ssh keys from password store."
    (interactive)
    (dwim-shell-command-on-marked-files
     "Restart ssh agent and add ssh keys from password store."
     "ssh-add-keys"
     :utils "ssh-add-keys"
     :silent-success t))
  (defun ff/dwim-shell-commands-set-keyboard-layout ()
    "Set default keyboard layout."
    (interactive)
    (dwim-shell-command-on-marked-files
     "Set default keyboard layout."
     "set_keyboard_layout"
     :utils "set_keyboard_layout"
     :silent-success t))
  (defun ff/dwim-shell-commands-rebot ()
    "Convert the marked robot framework xml files to html reports."
    (interactive)
    (dwim-shell-command-on-marked-files
     "Launch rebot to convert xml files to html reports."
     "rebot '<<f>>'"
     :utils "rebot"
     :silent-success t))
  (defun ff/dwim-shell-commands-mount-pauline ()
    "Mount Pauline's hard drives via sshfs."
    (interactive)
    (dwim-shell-command-on-marked-files
     "Mount Pauline's hard drives via sshfs."
     "sshfs-pauline"
     :utils "sshfs-pauline"
     :silent-success t))
  (defun ff/dwim-shell-commands-osd-vpn-connect ()
    "Connect to VPN from OSD, then enable proxy on success.
On the work machine, also switch Firefox to PAC."
    (interactive)
    (dwim-shell-command-on-marked-files
     "Connects to VPN from OSD."
     "osd-vpn-connect -k"
     :utils "osd-vpn-connect"
     :silent-success t
     :on-completion
     (lambda (buffer process)
       (if (= (process-exit-status process) 0)
           (progn
             (when ff/--proxy-env-backup (ff/proxy-enable))
             (when (ff/work-machine-p) (ff/--firefox-proxy-mode "auto"))
             (kill-buffer buffer))
         (message "osd-vpn-connect failed; proxy left unchanged")))))
  (defun ff/dwim-shell-commands-osd-vpn-disconnect ()
    "Disable proxy, then disconnect VPN from OSD.
On the work machine, also switch Firefox to no proxy."
    (interactive)
    (ff/proxy-disable)
    (when (ff/work-machine-p) (ff/--firefox-proxy-mode "none"))
    (dwim-shell-command-on-marked-files
     "Disconnects to VPN from OSD."
     "osd-vpn-disconnect"
     :utils "osd-vpn-disconnect"
     :silent-success t))
  (defun ff/dwim-shell-commands-wireguard-connect ()
    "Connect to Pauline."
    (interactive)
    (dwim-shell-command-on-marked-files
     "Connects to Pauline."
     "nmcli connection up pauline-vpn"
     :utils "nmcli"
     :silent-success t))
  (defun ff/dwim-shell-commands-wireguard-disconnect ()
    "Disconnects from Pauline."
    (interactive)
    (dwim-shell-command-on-marked-files
     "Disconnects from Pauline."
     "nmcli connection down pauline-vpn"
     :utils "nmcli"
     :silent-success t))
  (defun ff/vpn-connect ()
    "Connect to the VPN of the current machine."
    (interactive)
    (if (ff/work-machine-p)
        (ff/dwim-shell-commands-osd-vpn-connect)
      (ff/dwim-shell-commands-wireguard-connect)))
  (defun ff/vpn-disconnect ()
    "Disconnect from the VPN of the current machine."
    (interactive)
    (if (ff/work-machine-p)
        (ff/dwim-shell-commands-osd-vpn-disconnect)
      (ff/dwim-shell-commands-wireguard-disconnect)))
  :init
  (with-eval-after-load 'dired
    (keymap-set dired-mode-map "<remap> <dired-do-async-shell-command>" #'dwim-shell-command)
    (keymap-set dired-mode-map "<remap> <dired-do-shell-command>" #'dwim-shell-command)
    (keymap-set dired-mode-map "<remap> <dired-smart-shell-command>" #'dwim-shell-command)
    (keymap-set dired-mode-map "C-d j" #'dwim-shell-commands-join-as-pdf)
    (keymap-set dired-mode-map "C-d r" #'dwim-shell-commands-reorient-image)
    (keymap-set dired-mode-map "C-d v" #'dwim-shell-commands-video-to-mp3)
    (keymap-set dired-mode-map "C-d m" #'dwim-shell-commands-audio-to-mp3)
    (keymap-set dired-mode-map "C-d z" #'dwim-shell-commands-zip)
    (keymap-set dired-mode-map "C-d o" #'ff/dwim-shell-commands-rebot)
    (keymap-set dired-mode-map "D" #'ff/dwim-shell-commands-trash))
  :bind
  (:map global-map
        ("C-x D g" . dwim-shell-commands-kill-gpg-agent)
        ("C-x D p" . dwim-shell-commands-kill-process)
        ("C-x D s" . ff/dwim-shell-commands-add-ssh-keys)
        ("C-x D k" . ff/dwim-shell-commands-set-keyboard-layout)
        ("C-x D m" . ff/dwim-shell-commands-mount-pauline)
        ("C-x D c" . ff/vpn-connect)
        ("C-x D d" . ff/vpn-disconnect)))

;; -------------------------------------------------------------------
;; Undo tree - make undos more powerful
;; -------------------------------------------------------------------
(use-package vundo
  :bind
  (:map global-map
        ("C-x u" . vundo)
        ("C-_" . undo)
        ("M-_" . undo-redo)))

;; -------------------------------------------------------------------
;; Credential management
;; -------------------------------------------------------------------
(unless (getenv "PASSWORD_STORE_DIR")
  (setenv "PASSWORD_STORE_DIR" (expand-file-name "~/.local/share/password-store")))

(require 'auth-source-pass)
(auth-source-pass-enable)

(require 'auth-source)
;; Do not allow unencrypted auth-sources. Use GPG
(customize-set-variable 'auth-sources
                        `(password-store ,(expand-file-name
                                           "authinfo.gpg"
                                           (getenv "PASSWORD_STORE_DIR"))))

(require 'epg)
;; Use the Emacs minibuffer for GPG pinentry
;; https://vxlabs.com/2021/03/21/gnupg-pinentry-via-the-emacs-minibuffer/
(customize-set-variable 'epa-pinentry-mode 'loopback)

(defvar ff/gpg-unlock-cache-seconds 300
  "Seconds after a successful unlock during which no new unlock is attempted.
Keep this below the `default-cache-ttl' of gpg-agent (600 seconds).")

(defvar ff/--gpg-last-unlock nil
  "Time of the last successful unlock by `ff/unlock-first-gpg-key'.")

(defun ff/unlock-first-gpg-key-maybe (&rest _)
  "Unlock the first GPG key unless it was unlocked recently.
See `ff/gpg-unlock-cache-seconds'.  Always returns t, so it can be used
as :before-while advice without blocking the advised function."
  (unless (and ff/--gpg-last-unlock
               (< (float-time (time-since ff/--gpg-last-unlock))
                  ff/gpg-unlock-cache-seconds))
    (ff/unlock-first-gpg-key))
  t)

(defun ff/unlock-first-gpg-key ()
  "Identify the first available private GPG key and unlock it by signing a test string.
Allow up to three passphrase attempts.  Returns t."
  (interactive)
  (let* ((context (epg-make-context 'OpenPGP))
         ;; Filter for secret/private keys only
         (keys (epg-list-keys context nil t)))
    (if (null keys)
        (message "No private GPG keys found.")
      (let* ((first-key (car keys))
             (key-id (epg-sub-key-id (car (epg-key-sub-key-list first-key))))
             (attempts 0)
             prompted done)
        (epg-context-set-passphrase-callback
         context (lambda (ctx id data)
                   (prog1 (epa-passphrase-callback-function ctx id data)
                     (setq prompted t))))
        (while (not done)
          (setq attempts (1+ attempts)
                prompted nil)
          (condition-case err
              (progn
                ;; Attempt to sign a dummy string to trigger the pinentry/unlock
                (epg-sign-string context "unlock-test" 'detach)
                (setq ff/--gpg-last-unlock (current-time))
                (message "Successfully unlocked key: %s" key-id)
                (setq done t))
            (error
             (if (and (eq (car err) 'epg-error) prompted (< attempts 3))
                 (message "Failed to unlock key %s; try again." key-id)
               (message "Failed to unlock key %s: %s" key-id (error-message-string err))
               (setq done t)))))))
    t))

(keymap-global-set "C-c g" 'ff/unlock-first-gpg-key)

(use-package pass
  :commands pass
  :custom (pass-show-keybindings nil))

;; -------------------------------------------------------------------
;; Auto-saving changed files when they lose focus
;; -------------------------------------------------------------------
(customize-set-variable 'auto-save-default nil)

;; (use-package super-save
;;   :custom
;;   (super-save-auto-save-when-idle nil)
;;   :hook
;;   (after-init . super-save-mode))

(defun ff/buffer-guardian-not-focused ()
  "Return nil when the current buffer is the focused (actively edited) one.
Buffer-guardian skips a buffer when any predicate returns nil, so this
prevents auto-saving the buffer in the selected window.  Formatters like
apheleia therefore never reformat the buffer under point on an automatic
save; it is only formatted on an explicit manual save.

`minibuffer-selected-window' is preferred over `selected-window' so the
editing buffer is still recognized as focused while a minibuffer (e.g. a
completion or `M-x' prompt) is active."
  (not (eq (current-buffer)
           (window-buffer (or (minibuffer-selected-window)
                              (selected-window))))))

(use-package buffer-guardian
  :custom
  ;; Only auto-save buffers that are not currently focused, so the buffer
  ;; being actively edited is never reformatted under point on auto-save.
  (buffer-guardian-predicate-functions '(ff/buffer-guardian-not-focused))

  ;; When non-nil, include remote files in the auto-save process
  (buffer-guardian-inhibit-saving-remote-files t)

  ;; When non-nil, buffers visiting nonexistent files are not saved
  (buffer-guardian-inhibit-saving-nonexistent-files nil)

  ;; Save the buffer even if the window change results in the same buffer
  (buffer-guardian-save-on-same-buffer-window-change t)

  ;; Non-nil to enable verbose mode to log when a buffer is automatically saved
  (buffer-guardian-verbose nil)

  ;; Pre-save all package-managed buffers before native save commands run
  ;; Advise `save-some-buffers' to use `buffer-guardian' logic.
  ;; When non-nil and `buffer-guardian-mode' is active, this intercepts
  ;; `save-some-buffers' to silently pre-save package-managed buffers before
  ;; allowing the native command to run normally.
  (buffer-guardian-override-save-some-buffers nil)

  ;; Save all buffers after N seconds of user idle time. (Disabled by default)
  ;; (buffer-guardian-save-all-buffers-idle 30)

  ;; Save all buffers every N seconds. (Disabled by default)
  ;; (buffer-guardian-save-all-buffers-interval (* 60 30))

  :init
  (buffer-guardian-mode 1))

;; -------------------------------------------------------------------
;; Popper - handle pop up buffers nicely
;; -------------------------------------------------------------------
(use-package popper
  :custom
  (popper-reference-buffers '("\\*Messages\\*"
                              "Output\\*$"
                              "\\*Async Shell Command\\*"
                              "\\*Dogears List\\*"
                              "\\*Backtrace\\*"
                              magit-process-mode
                              help-mode
                              helpful-mode
                              compilation-mode
                              reverso-result-mode
                              special-mode
                              flymake-diagnostics-buffer-mode
                              elisp-compile-mode))
  :hook
  (after-init . popper-mode)
  (after-init . popper-echo-mode)
  :config
  ;; group poppers by project.el projects
  (with-eval-after-load 'project
    (customize-set-variable 'popper-group-function #'popper-group-by-project))
  :bind
  (:map global-map
        ("C-*" . popper-toggle)
        ("M-*" . popper-cycle)
        ("C-M-*" . popper-toggle-type)))

;; -------------------------------------------------------------------
;; Ripgrep integration
;; -------------------------------------------------------------------
(setopt grep-use-headings t)

(use-package rg
  :straight (rg :type git :host github :repo "fabianfranzelin/rg.el")
  :preface
  (defun ff/rg-menu ()
    "Load rg and show its menu."
    (interactive)
    (require 'rg)
    (call-interactively #'rg-menu))
  :bind
  ("C-c s" . ff/rg-menu)
  :config
  (rg-enable-menu)
  ;; `eval' delays expanding the autoloaded `rg-define-search' macro,
  ;; which would otherwise load rg while Emacs starts
  (eval
   '(rg-define-search ff/rg-current-dir
      "Search for thing at point in files matching the current file
    under the current directory."
      :dir current
      :flags ("--hidden")
      :query ask
      :format literal
      :menu ("Search" "a" "(ff) Current folder"))
   t)
  (eval
   '(rg-define-search ff/rg-current-project
      "Search for thing at point in files matching the current file
    under the project directory."
      :dir (ff/project-root)
      :flags ("--hidden")
      :query ask
      :format literal
      :menu ("Search" "P" "(ff) Project"))
   t))

;; -------------------------------------------------------------------
;; Fuzzy finder like fzf: In contrast to project.el it includes also
;; files that are not under version control
;; -------------------------------------------------------------------
(use-package affe
  :preface
  (defun ff/affe-find-here ()
    "Start the fuzzy find in the current directory."
    (interactive)
    (affe-find default-directory))
  (defun ff/affe-grep-here ()
    "Start the fuzzy grep in the current directory."
    (interactive)
    (affe-grep default-directory))
  ;; search also in hidden and ignored files by git
  :custom
  ;; Extend the search for hidden and ignored (-uu) as well as for a
  ;; case sensitive (-s) content
  (affe-find-command
   (cond
    ((executable-find "rg") "rg --color=never --files -uu -s")
    (t "find -not ( -wholename */.* -prune ) -type f")))
  (affe-grep-command
   (cond
    ((executable-find "rg") "rg -uu -s --null --color=never --max-columns=1000 --no-heading --line-number -v ^$ .")
    (t "grep -I -r --exclude=.* --exclude-dir=.* --null --color=never --line-number -v ^$")))
  :init
  (with-eval-after-load 'embark
    (keymap-set embark-file-map "a" #'affe-find))
  :config
  ;; use orderless as expression compiler
  (defun ff/affe-orderless-regexp-compiler (input _type _ignorecase)
    "Compile INPUT with orderless for affe."
    (setq input (cdr (orderless-compile input)))
    (cons input (apply-partially #'orderless--highlight input t)))
  (setq affe-regexp-compiler #'ff/affe-orderless-regexp-compiler)
  :bind
  (:map global-map
        ("M-s a g" . affe-grep)
        ("M-s a G" . ff/affe-grep-here)
        :map project-prefix-map
        ("a" . affe-find)
        ("A" . ff/affe-find-here)))

;; -------------------------------------------------------------------
;; Dogears: automatically bookmarks positions in buffers
;; -------------------------------------------------------------------
(use-package dogears
  :hook
  (after-init . dogears-mode)
  :custom
  (dogears-idle 0.2)
  (dogears-limit 50)
  :init
  (defvar-keymap ff/dogears-repeat-map
    :doc "Repeat map for navigating dogears: M-g M-b M-b ..."
    :repeat t
    "M-b" #'dogears-back
    "M-f" #'dogears-forward)
  :bind
  (:map global-map
        ("M-g M-b" . dogears-back)
        ("M-g M-f" . dogears-forward)))

;; -------------------------------------------------------------------
;; Drag stuff around with M-up/down
;; -------------------------------------------------------------------
(use-package drag-stuff
  :config (drag-stuff-global-mode t)
  :bind
  (:map global-map
        ("M-p" . drag-stuff-up)
        ("M-<up>" . drag-stuff-up)
        ("M-n" . drag-stuff-down)
        ("M-<down>" . drag-stuff-down)))

;; -------------------------------------------------------------------
;; Yasnippet
;; -------------------------------------------------------------------
(defun ff/yas-rst-label (text)
  "Create labels for sections in rst.
TEXT: title"
  (downcase (replace-regexp-in-string " \\|:\\|-" "_" text)))

(use-package yasnippet
  :custom
  (yas-wrap-around-region t)
  (yas-verbosity 1)
  :hook
  ;; enable yas everywhere
  (after-init . yas-global-mode)
  :bind
  (:map global-map
        ("C-c y" . yas-insert-snippet)))

(use-package yasnippet-snippets
  :after yasnippet)

(with-eval-after-load 'yasnippet-snippets
  ;; make snippets available in ts-modes when not already available
  (dolist (element
           '(("sh-mode" . "bash-ts-mode")
             ("js-mode" . "js-ts-mode")
             ("typescript-mode" . "typescript-ts-mode")
             ("json-mode" . "json-ts-mode")
             ("css-mode" . "css-ts-mode")
             ("c-mode" . "c-ts-mode")
             ("c++-mode" . "c++-ts-mode")
             ("java-mode" . "java-ts-mode")
             ("python-mode" . "python-ts-mode")
             ("dockerfile-mode" . "dockerfile-ts-mode")
             ("cmake-mode" . "cmake-ts-mode")
             ("yaml-mode" . "yaml-ts-mode")
             ("markdown-mode" . "markdown-ts-mode")))
    (let* ((parent-mode (car element))
           (target-mode (cdr element))
           (target-folder (expand-file-name target-mode yasnippet-snippets-dir)))
      (unless (file-exists-p target-folder)
        (make-directory target-folder t)
        (with-temp-file (expand-file-name ".yas-parents" target-folder)
          (insert parent-mode)))))

  ;; update snippet directories
  ;; add personal snippets directory
  (customize-set-variable 'yas-snippet-dirs `(,(expand-file-name "snippets/" emacs-config-home)
                                              ,yasnippet-snippets-dir)))

;; -------------------------------------------------------------------
;; Avy: Jump in buffer with three key strokes
;; -------------------------------------------------------------------
(use-package avy
  :custom
  (avy-timeout 0.1)
  :bind
  (:map global-map
        ("M-g c" . avy-goto-char-timer)))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Zoom globally for all buffers
(use-package zoom-frm
  :init
  (defvar-keymap ff/zoom-frm-repeat-map
    :doc "Repeat map for zooming: C-c + + + ..."
    :repeat t
    "+" #'zoom-frm-in
    "-" #'zoom-frm-out)
  :bind
  (:map global-map
        ("C-c +" . zoom-frm-in)
        ("C-c -" . zoom-frm-out)))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Rotate and save images

(defun ff/image-save-all-modifications ()
  "Save the cropped image buffer data and bake in any active visual rotation using mogrify."
  (interactive)
  (let ((file (buffer-file-name))
        ;; Extract the visual rotation angle from the active display properties
        (img (get-text-property (point-min) 'display)))
    (if (and file (derived-mode-p 'image-mode))
        (let ((rotation (if (eq (car-safe img) 'image) (or (plist-get (cdr img) :rotation) 0) 0)))

          ;; Step 1: Save native buffer data if it was modified (e.g., via 'i c' crop)
          (when (buffer-modified-p)
            (let ((inhibit-read-only t))
              ;; Write the raw cropped bytes from the buffer directly over the file
              (write-region (point-min) (point-max) file nil 'quiet)))

          ;; Step 2: If a visual rotation is active, bake it in using mogrify
          (if (= rotation 0)
              (message "Image saved successfully (cropped).")
            ;; Execute mogrify to perform an in-place rotation on the disk file
            (call-process "mogrify" nil nil nil "-rotate" (number-to-string rotation) file)
            (message "Image saved successfully (cropped and rotated %d degrees)." rotation))

          ;; Step 3: Flush Emacs render cache, reload the clean file, and unmark modified flag
          (clear-image-cache)
          (revert-buffer t t t)
          (set-buffer-modified-p nil))
      (message "No valid image file found in the current buffer."))))

;; Bind the comprehensive save function to C-x C-s inside image-mode
(with-eval-after-load 'image-mode
  (keymap-set image-mode-map "C-x C-s" #'ff/image-save-all-modifications))

(provide 'ff-core)

;;; ff-core.el ends here
