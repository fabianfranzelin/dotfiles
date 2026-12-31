;;; ff-project-management.el --- Setup project.el, etc. -*- lexical-binding: t; -*-

;;; Commentary:
;; Configuration for project.el and surrounding stuff

;;; Code:

;; -------------------------------------------------------------------
;; Tab bar: one tab per project
;; -------------------------------------------------------------------
(use-package tab-bar
  :straight (:type built-in)
  :hook
  (after-init . tab-bar-mode)
  :custom
  ;; Don't turn on tab-bar-mode when tabs are created
  (tab-bar-show nil)
  :bind
  (:map global-map
        ("C-x t n" . tab-new)
        ;; after a tab is closed, the *scratch* tab appears
        ;; automatically; Hence, we close that one as well after
        ;; closing the actually intended one to actually get to the
        ;; previous user tab.
        ("C-x t w" . tab-close)))

;; -------------------------------------------------------------------
;; Tasks
;; -------------------------------------------------------------------
(defun ff/run-command-runner-vterm (command-line buffer-base-name output-buffer)
  "Command runner based on `vterm-mode'.

Executes COMMAND-LINE in buffer OUTPUT-BUFFER.  Name the process
BUFFER-BASE-NAME.

COMMAND-LINE: command to run
BUFFER-BASE-NAME: name of the buffer
OUTPUT-BUFFER: buffer to run the command in"
  (require 'vterm)
  (let ((vterm-buffer-name (ff/vterm-buffer-name (substring (buffer-name output-buffer) 7 -1))))
    (with-current-buffer output-buffer
      (rename-buffer vterm-buffer-name)
      (vterm-mode)
      (vterm-send-string command-line)
      (vterm-send-return))))

(defun ff/run-command-runner-ghostel (command-line _buffer-base-name output-buffer)
  "Command runner based on `ghostel-mode'.

Executes COMMAND-LINE in an interactive shell in buffer OUTPUT-BUFFER,
which stays open after the command has finished.

COMMAND-LINE: command to run
_BUFFER-BASE-NAME: name of the buffer
OUTPUT-BUFFER: buffer to run the command in"
  (require 'ghostel)
  (let ((name (ff/ghostel-buffer-name (substring (buffer-name output-buffer) 7 -1)))
        (shell (ensure-list ghostel-shell)))
    (with-current-buffer output-buffer
      (rename-buffer name)
      (ghostel-exec output-buffer (car shell) (cdr shell))
      (ghostel-send-string command-line)
      (ghostel-send-key "return"))))

;; define make tasks
(defun run-command-recipe-ff/cc ()
  "Define Make recipes for run command package."
  (list
   ;; make
   (when-let* ((project-dir (locate-dominating-file default-directory "build"))
               (build-dir (expand-file-name "build" project-dir)))
     (list :command-name "build:make"
           :command-line "make"
           :working-dir build-dir))
   ;; cmake from current directory
   (when (file-exists-p (expand-file-name "CMakeLists.txt" default-directory))
     (list :command-name "build:cmake"
           :command-line "mkdir -p build && cd build && cmake .."
           :working-dir default-directory))))

(use-package run-command
  :custom
  (run-command-default-runner #'run-command-runner-compile))

;; -------------------------------------------------------------------
;; Project (built in project handling mode; similar to projectile)
;; -------------------------------------------------------------------
(defun ff/project-root ()
  "Provide path to project root directory."
  (expand-file-name (project-root (project-current t))))

(defun ff/tab-bar--names (&optional tabs frame)
  "Return the list of tabs sorted by name.
TABS: tabs as alist
FRAME: frame"
  (let* ((tabs (or tabs (funcall tab-bar-tabs-function frame))))
    (mapcar (lambda (tab) (alist-get 'name tab)) tabs)))

(defun ff/project-name (dir)
  "Define the name of a project as the name of the root directory.

DIR: root directory of project"
  (let ((name (file-name-nondirectory (directory-file-name (file-name-directory dir))))
        (host (file-remote-p dir 'host)))
    (if host (format "%s@%s" name host) name)))

(defun ff/project--switch-to-tab (project-dir)
  "Switch to the tab named after PROJECT-DIR, creating it if needed."
  (let ((project-name (ff/project-name project-dir)))
    (unless (member project-name (ff/tab-bar--names))
      (tab-bar-new-tab)
      (tab-rename project-name))
    (tab-bar-switch-to-tab project-name)))

(defun ff/project-project-tab ()
  "Switch to a workspace with the project name."
  (interactive)
  (ff/project--switch-to-tab (project-prompt-project-dir)))

(defun ff/project-switch-project (&optional project)
  "Switch to a workspace with the project name.
PROJECT: path to project"
  (interactive)
  (let ((project-dir (or project (project-prompt-project-dir))))
    (ff/project--switch-to-tab project-dir)
    (project-switch-project project-dir)))

(defun ff/project-magit ()
  "Show the Git status of the current project."
  (interactive)
  (magit-status (locate-dominating-file (project-root (project-current t)) ".git")))

(defun ff/project-vterm ()
  "Start a new vterm in the root directory of the current project."
  (interactive)
  (ff/start-vterm-in-dir (project-root (project-current t))))

(defun ff/project-ghostel ()
  "Start a new ghostel in the root directory of the current project."
  (interactive)
  (ff/start-ghostel-in-dir (project-root (project-current t))))

(use-package project
  :straight (:type built-in)
  :custom
  (project-switch-commands '((project-find-file "Find file")
                             (project-find-dir "Find directory")
                             (ff/project-magit "Magit")
                             (project-dired "Dired")
                             (project-vc-dir "VC-Dir")
                             (affe-find "Fuzzy find")
                             (agent-shell "Agent")
                             (ff/project-ghostel "Ghostel")))
  (project-vc-extra-root-markers '(".project.el"))
  (project-vc-ignores '("build/" "install/" ".*cache/" "__pycache__"))
  :bind
  (:map project-prefix-map
        ("P" . ff/project-switch-project)
        ("g" . ff/project-magit)
        ("v" . project-vc-dir)
        ("t" . ff/project-project-tab)
        ("C" . run-command)
        ("a" . agent-shell)
        ("m" . ff/project-ghostel)))

;; `vc-ignore-dir-regexp' excludes Tramp paths (see ff-core.el) to keep
;; VC off remote files, but `project-try-vc' reuses it as the stop
;; regexp for its root search, which disables projects on remote hosts.
(define-advice project-try-vc (:around (fn dir) ff/allow-remote)
  (let ((vc-ignore-dir-regexp (if (file-remote-p dir)
                                  locate-dominating-stop-dir-regexp
                                vc-ignore-dir-regexp)))
    (funcall fn dir)))

;; Ignore certain folders for project.el ;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;,
(defun ff/project--ignored-roots ()
  "Return directory prefixes whose projects should not be remembered."
  (list
   (file-name-as-directory
    (expand-file-name (or (getenv "XDG_CACHE_HOME") "~/.cache")))
   (file-name-as-directory
    (expand-file-name "straight/repos" user-emacs-directory))))

(defun ff/project--ignored-p (dir)
  "Return non-nil when DIR is below an ignored project root."
  (let ((root (expand-file-name dir)))
    (seq-some (lambda (prefix) (string-prefix-p prefix root))
              (ff/project--ignored-roots))))

;; Do not persist transient projects, such as package source checkouts.
(define-advice project-remember-project
    (:before-while (pr &optional _no-write) ff/skip-ignored-projects)
  (not (ff/project--ignored-p (project-root pr))))

;; Pruned entries are persisted the next time project.el writes its list.
(with-eval-after-load 'project
  (when (and (boundp 'project--list) (listp project--list))
    (setq project--list
          (seq-remove (lambda (entry) (ff/project--ignored-p (car entry)))
                      project--list))))

(use-package time-zones
  :straight (:host github :repo "xenodium/time-zones" :branch "main")
  :config
  (setq time-zones--city-list-file
        (expand-file-name "time-zones.el" local-lisp-path)))

(provide 'ff-project-management)

;;; ff-project-management.el ends here
