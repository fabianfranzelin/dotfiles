;;; ff-ensure-system-packages --- Install system packages easily -*- lexical-binding: t; -*-
;;; Commentary:
;;; Provides helper functions to declare the system packages the
;;; configuration depends on.  Declaring a package is cheap: it only
;;; registers it.  Nothing is installed while Emacs starts.  Shortly
;;; after startup, missing packages are reported in the echo area and
;;; can be installed in one go with M-x ff/install-missing-system-packages.

;;; Code:

(require 'compile)
(require 'subr-x)

;; always use a new buffer for `async-shell-command' (M-&) when one is busy
(setq async-shell-command-buffer 'new-buffer)

(defmacro ff/with-global-env (&rest body)
  "Run BODY with the global (host) environment.
Buffers managed by `envrc-mode' have a buffer-local, possibly pure
environment (e.g. a Nix dev shell).  System package checks must always
look at the host, otherwise opening a project would trigger installs."
  (declare (indent 0))
  `(let ((process-environment (default-value 'process-environment))
         (exec-path (default-value 'exec-path)))
     (with-temp-buffer
       ,@body)))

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

;; -------------------------------------------------------------------
;; Registry of required system packages
;; -------------------------------------------------------------------
(defvar ff/system-packages nil
  "Registered system packages.
Each entry is a plist with the keys :manager (one of `apt', `snap',
`npm' and `python'), :package, :executable, :version and :with.")

(defun ff/ensure-system-package (manager package-name &optional executable version with)
  "Register PACKAGE-NAME to be installed with MANAGER.

MANAGER: one of `apt', `snap', `npm' or `python'.
EXECUTABLE: command name or absolute file path whose presence marks
the package as installed.  Packages without EXECUTABLE are never
reported as missing.
VERSION: optional version to install (python only).
WITH: optional list of additional packages that are installed into
the same environment (python only, e.g. plugins)."
  (setq ff/system-packages
        (cons (list :manager manager :package package-name
                    :executable executable :version version :with with)
              (seq-remove (lambda (entry)
                            (and (eq (plist-get entry :manager) manager)
                                 (equal (plist-get entry :package) package-name)))
                          ff/system-packages))))

(defun ff/ensure-apt-package (package-name &optional executable)
  "Register the apt package PACKAGE-NAME.
EXECUTABLE: command or absolute file that marks it as installed."
  (ff/ensure-system-package 'apt package-name executable))

(defun ff/ensure-snap-package (package-name &optional executable)
  "Register the snap package PACKAGE-NAME.
EXECUTABLE: command or absolute file that marks it as installed."
  (ff/ensure-system-package 'snap package-name executable))

(defun ff/ensure-npm-package (package-name &optional executable)
  "Register the global npm package PACKAGE-NAME.
EXECUTABLE: command or absolute file that marks it as installed."
  (ff/ensure-system-package 'npm package-name executable))

(defun ff/ensure-python-package (package-name &optional version executable with)
  "Register the python tool PACKAGE-NAME.
VERSION: version to install.
EXECUTABLE: command that marks it as installed.
WITH: list of additional packages (e.g. plugins) for the same environment."
  (ff/ensure-system-package 'python package-name executable version with))

(defun ff/--system-package-installed-p (entry)
  "Return non-nil when the system package ENTRY is installed."
  (let ((exe (plist-get entry :executable)))
    (or (null exe)
        (ff/with-global-env
          (or (executable-find exe)
              (and (file-name-absolute-p exe) (file-exists-p exe)))))))

(defun ff/missing-system-packages ()
  "Return the registered system packages that are not installed."
  (seq-remove #'ff/--system-package-installed-p (reverse ff/system-packages)))

(defun ff/--python-package-spec (entry)
  "Return the pip requirement specifier for ENTRY."
  (let ((name (plist-get entry :package))
        (version (plist-get entry :version)))
    (if version (format "%s==%s" name version) name)))

(defun ff/--python-install-command (entry)
  "Return the shell command that installs the python tool ENTRY.
Uses `uv tool install' when uv is available (isolated environment per
tool), and falls back to a user installation with pip otherwise."
  (let ((spec (ff/--python-package-spec entry))
        (with (plist-get entry :with)))
    (if (ff/with-global-env (executable-find "uv"))
        (mapconcat #'identity
                   (append (list "uv tool install --upgrade"
                                 (shell-quote-argument spec))
                           (mapcan (lambda (pkg)
                                     (list "--with" (shell-quote-argument pkg)))
                                   with))
                   " ")
      (mapconcat #'identity
                 (append (list "python3 -m pip install --user --upgrade"
                               (shell-quote-argument spec))
                         (mapcar #'shell-quote-argument with))
                 " "))))

(defun ff/--system-packages-of (manager entries)
  "Return the package names of ENTRIES that are installed with MANAGER."
  (mapcar (lambda (entry) (shell-quote-argument (plist-get entry :package)))
          (seq-filter (lambda (entry) (eq (plist-get entry :manager) manager))
                      entries)))

(defun ff/install-missing-system-packages (&optional all)
  "Install all registered system packages that are missing.
With prefix argument ALL, (re)install every registered package."
  (interactive "P")
  (let* ((entries (if all (reverse ff/system-packages) (ff/missing-system-packages)))
         (apt (ff/--system-packages-of 'apt entries))
         (snap (ff/--system-packages-of 'snap entries))
         (npm (ff/--system-packages-of 'npm entries))
         (python (seq-filter (lambda (entry) (eq (plist-get entry :manager) 'python))
                             entries))
         (sudo-cmds (delq nil (list (when apt (concat "apt install -y " (string-join apt " ")))
                                    (when snap (concat "snap install " (string-join snap " "))))))
         (user-cmds (delq nil (append
                               (list (when npm (concat "npm install -g " (string-join npm " "))))
                               (mapcar #'ff/--python-install-command python)))))
    (cond
     ((null entries)
      (message "All registered system packages are installed."))
     ((y-or-n-p (format "Install %s? "
                        (mapconcat (lambda (entry) (plist-get entry :package)) entries ", ")))
      (let ((default-directory (expand-file-name "~/")))
        (when sudo-cmds
          (ff/--async-sudo-shell-command (string-join sudo-cmds "; ")))
        (when user-cmds
          (ff/with-global-env
            (ff/--compile-command (string-join user-cmds "; ")))))))))

(defun ff/report-missing-system-packages ()
  "Report missing system packages in the echo area."
  (interactive)
  (if-let* ((missing (ff/missing-system-packages)))
      (message "Missing system packages: %s.  Run M-x ff/install-missing-system-packages"
               (mapconcat (lambda (entry) (plist-get entry :package)) missing ", "))
    (when (called-interactively-p 'interactive)
      (message "All registered system packages are installed."))))

(add-hook 'emacs-startup-hook
          (lambda () (run-with-idle-timer 10 nil #'ff/report-missing-system-packages)))

(provide 'ff-ensure-system-packages)

;;; ff-ensure-system-packages.el ends here
