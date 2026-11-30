;;; ff-programming-bazel.el --- Bazel setup -*- lexical-binding: t; -*-

;;; Commentary:
;; all the configuration for Bazel projects

;;; Code:

;; Common functions
(require 'ff-common)

;; -----------------------------------------------------------------------------------
;; Bazel helpers
;; -----------------------------------------------------------------------------------
(defun ff/bazel--project-root ()
  "Return the absolute path of the enclosing Bazel workspace, or nil."
  (let ((root (locate-dominating-file default-directory "MODULE.bazel")))
    (and root (expand-file-name root))))

(defvar ff/bazel--output-path-cache (make-hash-table :test 'equal)
  "Cache mapping Bazel project roots to their `bazel info output_path'.")

(defun ff/bazel--output-path (project-dir)
  "Return `bazel info output_path' for PROJECT-DIR, cached."
  (or (gethash project-dir ff/bazel--output-path-cache)
      (puthash project-dir
               (string-trim
                (shell-command-to-string
                 (format "cd %s && bazel info output_path 2>/dev/null"
                         (shell-quote-argument project-dir))))
               ff/bazel--output-path-cache)))

(defun ff/bazel-target-output-files ()
  "Fuzzy-select a Bazel target and show the paths of its output files.
Lists all targets under //... via `bazel query', prompts with
`completing-read' (works with vertico + orderless as a fuzzy find),
then uses `bazel cquery --output=files' to resolve the target's actual
output artifacts.  The resulting absolute paths are shown in a
dedicated buffer and copied to the kill ring."
  (interactive)
  (let* ((project-dir (or (ff/bazel--project-root)
                          (user-error "Not inside a Bazel workspace (no MODULE.bazel)")))
         (default-directory project-dir)
         (_ (message "Querying Bazel targets..."))
         (targets-raw (string-trim
                       (shell-command-to-string
                        (format "cd %s && bazel query --keep_going \"//...\" 2>/dev/null"
                                (shell-quote-argument project-dir)))))
         (targets (split-string targets-raw "\n" t))
         (_ (unless targets (user-error "No Bazel targets found")))
         (target (completing-read "Bazel target: " targets nil t))
         (_ (message "Building %s..." target))
         (_ (shell-command-to-string
             (format "cd %s && bazel build %s 2>/dev/null"
                     (shell-quote-argument project-dir)
                     (shell-quote-argument target))))
         (_ (message "Resolving output files for %s..." target))
         (files-raw (string-trim
                     (shell-command-to-string
                      (format "cd %s && bazel cquery %s --output=files 2>/dev/null"
                              (shell-quote-argument project-dir)
                              (shell-quote-argument target)))))
         (rel-files (split-string files-raw "\n" t))
         (output-path (ff/bazel--output-path project-dir))
         (abs-files
          (mapcar (lambda (f)
                    (cond
                     ((file-name-absolute-p f) f)
                     ((string-prefix-p "bazel-out/" f)
                      ;; bazel-out/<cfg>/bin/... -> <output_path>/<cfg>/bin/...
                      (expand-file-name (substring f (length "bazel-out/"))
                                        output-path))
                     (t (expand-file-name f project-dir))))
                  rel-files)))
    (cond
     ((null abs-files)
      (message "Target %s has no output files" target))
     ((= (length abs-files) 1)
      (kill-new (car abs-files))
      (if (not (file-exists-p (car abs-files)))
          (user-error "Output file does not exist (path copied to kill ring): %s"
                      (car abs-files))
        (minibuffer-with-setup-hook
            (lambda () (insert (car abs-files)))
          (call-interactively #'find-file))))
     (t
      (with-current-buffer (get-buffer-create "*bazel outputs*")
        (let ((inhibit-read-only t))
          (erase-buffer)
          (dolist (f abs-files)
            (insert (format "%s:1:\n" f))))
        (goto-char (point-min))
        (grep-mode)
        (display-buffer (current-buffer)))
      (message "%d output file(s) for %s" (length abs-files) target)))
    abs-files))

(defun ff/bazel-clean ()
  "Run `bazel clean --expunge' from the enclosing Bazel workspace root."
  (interactive)
  (let* ((project-dir (or (ff/bazel--project-root)
                          (user-error "Not inside a Bazel workspace (no MODULE.bazel)")))
         (default-directory project-dir))
    (compile "bazel clean --expunge --async")))

(defun ff/bazel-query (query)
  "Run `bazel query' with QUERY from the enclosing Bazel workspace root."
  (interactive "sBazel query: ")
  (let* ((project-dir (or (ff/bazel--project-root)
                          (user-error "Not inside a Bazel workspace (no MODULE.bazel)")))
         (default-directory project-dir))
    (compile (format "bazel query --keep_going --output=label %s"
                     (shell-quote-argument query)))))

(defun ff/bazel-build-current-package ()
  "Run `bazel build' on the Bazel package containing the current buffer's file."
  (interactive)
  (let* ((project-dir (or (ff/bazel--project-root)
                          (user-error "Not inside a Bazel workspace (no MODULE.bazel)")))
         (start (or buffer-file-name
                    (and (derived-mode-p 'dired-mode) default-directory)))
         (target
          (if (not start)
              ;; Not visiting a file (e.g. a Magit buffer): build the whole repo.
              "//..."
            (let* ((pkg-dir (locate-dominating-file
                             start
                             (lambda (dir)
                               (or (file-exists-p (expand-file-name "BUILD" dir))
                                   (file-exists-p (expand-file-name "BUILD.bazel" dir))))))
                   (_ (unless pkg-dir
                        (user-error "No BUILD file found above %s" start)))
                   (rel (file-relative-name (expand-file-name pkg-dir)
                                            (expand-file-name project-dir)))
                   (pkg (directory-file-name (if (string= rel "./") "" rel))))
              (format "//%s:all" (if (string= pkg ".") "" pkg)))))
         (default-directory project-dir))
    (compile (format "bazel build %s" (shell-quote-argument target)))))

;; When completing Bazel targets (e.g. via `bazel-build'), automatically append
;; a "/" after completing a package name so the user can immediately keep
;; descending into subpackages with TAB (mimicking file-name completion).
;; We wrap the inner package-name completion table so that its candidates
;; already carry the trailing slash.  This works with all completion styles
;; (basic, orderless, ...) because the "/" is part of the candidate itself.
(defun ff/bazel--package-completion-add-slash (orig-fun &rest args)
  "Wrap ORIG-FUN's package completion table so candidates end with \"/\"."
  (let ((table (apply orig-fun args)))
    (lambda (string predicate action)
      (cond
       ;; all-completions: append "/" to every returned candidate.
       ((eq action t)
        (mapcar (lambda (c) (if (string-suffix-p "/" c) c (concat c "/")))
                (all-completions string table predicate)))
       ;; try-completion: if a unique exact package matches, return it with "/".
       ((null action)
        (let* ((bare (try-completion string table predicate)))
          (cond
           ((eq bare t) (concat string "/"))
           ((and (stringp bare)
                 (eq (try-completion bare table predicate) t))
            (concat bare "/"))
           ;; If try-completion returned a partial match that itself is also a
           ;; valid full candidate (bazel's table strips slashes, hiding the
           ;; exact-match signal), accept it as complete when it appears in
           ;; all-completions.
           ((and (stringp bare)
                 (member bare (all-completions bare table predicate)))
            (concat bare "/"))
           (t bare))))
       ;; test-completion: accept both "foo" and "foo/" forms.
       ((eq action 'lambda)
        (or (test-completion string table predicate)
            (and (string-suffix-p "/" string)
                 (test-completion (substring string 0 -1) table predicate))))
       (t (complete-with-action action table string predicate))))))

(advice-add 'bazel--target-package-completion-table-1 :around
            #'ff/bazel--package-completion-add-slash)

;; Never use cached test results: always re-run `bazel-test'.
(defvar bazel-command-options)

(defun ff/bazel--test-no-cache (orig-fun &rest args)
  "Run ORIG-FUN (`bazel-test') with test result caching disabled."
  (let ((bazel-command-options
         (append bazel-command-options '("--cache_test_results=no"))))
    (apply orig-fun args)))

(advice-add 'bazel-test :around #'ff/bazel--test-no-cache)

;; Bazel container - host mapping of compile commands.
(defvar ff/bazel-workspace-folder-container nil
  "Location of the workspace inside the container.")

(defun ff/bazel-container-host-bazel-compile-commands-mapping ()
  "Adjust the compile commands of Bazel to match the host systems paths."
  (interactive)
  (let* ((workspace-folder-host (directory-file-name (ff/project-root)))
         (compile-commands-file-path (expand-file-name "compile_commands.json" workspace-folder-host)))
    ;; replace the workspace folder
    (message "Replacing %s by %s" ff/bazel-workspace-folder-container workspace-folder-host)
    (ff/search-replace compile-commands-file-path
                       ff/bazel-workspace-folder-container
                       workspace-folder-host)))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;   auto-refresh compile_commands.json after every successful bazel build    ;
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defvar ff/bazel-auto-refresh-compile-commands t
  "When non-nil, run `bazel run //:refresh_compile_commands' after
every successful bazel build compilation.")

(defun ff/bazel-maybe-refresh-compile-commands (buffer status)
  "compilation-finish-functions hook: refresh compile_commands.json.
Triggers only when BUFFER's compilation command looks like a
`bazel build' and STATUS indicates success.  Skips itself to avoid
infinite loops.  Emits messages on failure instead of popping up
windows.  When `ff/bazel-workspace-folder-container' is non-nil, remaps the
resulting compile_commands.json paths from the container to the host
via `ff/bazel-container-host-bazel-compile-commands-mapping'."
  (when (and ff/bazel-auto-refresh-compile-commands
             (string-match-p "finished" status)
             (not (string-match-p "compile_commands refresh"
                                  (buffer-name buffer)))
             (with-current-buffer buffer
               (and (bound-and-true-p compilation-arguments)
                    (string-match-p "bazel build"
                                    (or (car compilation-arguments) "")))))
    (let* ((project-dir (ff/bazel--project-root))
           (default-directory (or project-dir default-directory))
           (compilation-buffer-name-function
            (lambda (_) "*compile_commands refresh*"))
           (compilation-finish-functions
            (list (lambda (_buf st)
                    (cond
                     ((not (string-match-p "finished" st))
                      (message "compile_commands refresh failed: %s"
                               (string-trim st)))
                     (t
                      (when ff/bazel-workspace-folder-container
                        (ff/bazel-container-host-bazel-compile-commands-mapping))
                      (message "compile_commands.json refreshed.")))))))
      (compile "bazel run //:refresh_compile_commands"))))

(add-hook 'compilation-finish-functions
          #'ff/bazel-maybe-refresh-compile-commands)



;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;                                Main imports                                ;
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(use-package bazel
  :mode (("\\.bzl\\'" . bazel-mode)
         ("BUILD\\'" . bazel-mode)
         ("BUILD\\.bazel\\'" . bazel-mode)
         ("WORKSPACE\\'" . bazel-mode)
         ("WORKSPACE\\.bazel\\'" . bazel-mode))
  :bind (:map
         global-map
         ("C-c b b" . bazel-build)
         ("C-c b t" . bazel-test)
         ("C-c b r" . bazel-run)
         ("C-c b q" . ff/bazel-query)
         ("C-c b v" . bazel-coverage)
         ("C-c b l" . ff/bazel-clean)
         ("C-c b m" . ff/bazel-transient)
         ("C-c b o" . ff/bazel-target-output-files)
         ("C-c b c" . ff/bazel-build-current-package)))

;; use apheleia for formatting instead of bazel-buildifier package
(with-eval-after-load 'apheleia
  (add-hook 'bazel-mode-hook 'apheleia-mode)
  (setf (alist-get 'buildifier apheleia-formatters)
        '("buildifier" filepath))
  (setf (alist-get 'bazel-mode apheleia-mode-alist) 'buildifier))

;; eglot setup
(add-hook 'bazel-mode-hook #'eglot-ensure)

(with-eval-after-load 'eglot
  ;; register starpls as lsp server for bazel-mode (starlark lsp)
  (add-to-list 'eglot-server-programs
               '(bazel-mode .
                            ("starpls" "server"
                             "--experimental_infer_ctx_attributes"
                             "--experimental_use_code_flow_analysis"
                             "--experimental_enable_label_completions"))))

(defun ff/bazel-format-all-build-files ()
  "Format all BUILD files below `default-directory' with buildifier."
  (interactive)
  (shell-command "find . -type f \\( -name BUILD -o -name BUILD.bazel \\) -exec buildifier {} +"))

;; Transient menu for Bazel (similar to VSCode command palette)
(transient-define-prefix ff/bazel-transient ()
  "Bazel commands."
  ["Bazel"
   ["Build/Test/Run"
    ("b" "Build" bazel-build)
    ("t" "Test" bazel-test)
    ("r" "Run" bazel-run)
    ("c" "Coverage" bazel-coverage)]
   ["Query"
    ("q" "Query" ff/bazel-query)]
   ["Format"
    ("f" "Format file" apheleia-format-buffer)
    ("F" "Format all BUILD files" ff/bazel-format-all-build-files)]])

(provide 'ff-programming-bazel)

;;; ff-programming-bazel.el ends here
