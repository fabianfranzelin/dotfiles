;;; ff-programming-cc.el --- C/C++ setup -*- lexical-binding: t; -*-

;;; Commentary:
;; all the configuration for C/C++ projects
;; https://github.com/MaskRay/Config/blob/master/home/.config/doom/modules/private/my-cc/config.el

;; To specify a non-default build folder, place a .clangd file in your
;; projects root directory with the following content

;; CompileFlags:
;;   CompilationDatabase: ./<your specific build folder>


;;; Code:

;; -----------------------------------------------------------------------------------
;; C/C++

;; Common functions
(require 'ff-common)

;; install system dependencies
(require 'ff-ensure-system-packages)

;; -----------------------------------------------------------------------------------
;; Container handling

;; Get to work with Docker mounted workspaces: Usually, the docker
;; container I am running does not contain a

(defvar ff/cc-build-folder-container nil
  "Location of the folder where the compile_commands.json is located inside the container.")

(define-obsolete-variable-alias 'ff/cc-workspace-container
  'ff/cc-workspace-folder-container "2026-11")

(defvar ff/cc-workspace-folder-container "/workspace"
  "Location of the workspace inside the container.")

(defvar ff/cc-conan-cache-container nil
  "Location of the conan cache folder inside the container.")

(defvar ff/cc-conan-cache-host nil
  "Location of the conan cache folder on the host.")

(defun ff/container-host-compile-commands-mapping ()
  "Adjust the compile commands of CMake to match the host systems paths.
Path pairs whose container or host side is nil are skipped."
  (interactive)
  (let* ((workspace-folder-host (directory-file-name (ff/project-root)))
         (build-folder-host
          (if ff/cc-build-folder-container
              (expand-file-name ff/cc-build-folder-container workspace-folder-host)
            (locate-dominating-file default-directory "build")))
         (compile-commands-file-path (expand-file-name "compile_commands.json" build-folder-host)))
    (dolist (mapping `((,ff/cc-workspace-folder-container . ,workspace-folder-host)
                       (,ff/cc-conan-cache-container . ,ff/cc-conan-cache-host)))
      (when (and (car mapping) (cdr mapping))
        (message "Replacing %s by %s" (car mapping) (cdr mapping))
        (ff/search-replace compile-commands-file-path (car mapping) (cdr mapping))))))

(with-eval-after-load 'project
  ;; make sure that the compile commands are adjusted to the host system
  (keymap-set project-prefix-map "m" #'ff/container-host-compile-commands-mapping))

;; eglot hooks
(add-hook 'c++-ts-mode-hook #'eglot-ensure)
(add-hook 'c-ts-mode-hook #'eglot-ensure)

;; default indentation size
(setq c-ts-mode-indent-offset 4)

(with-eval-after-load 'eglot
  ;; make sure that system packages are available
  (ff/ensure-apt-package "clangd" "clangd")
  (ff/ensure-apt-package "clang" "clang")

  ;; register clangd as default lsp server in eglot
  (add-to-list 'eglot-server-programs `((c++-ts-mode c-ts-mode)
                                        . ("clangd"
                                           "-j=8"
                                           "--log=error"
                                           "--malloc-trim"
                                           "--background-index"
                                           "--clang-tidy"
                                           "--cross-file-rename"
                                           "--completion-style=detailed"
                                           "--pch-storage=memory"
                                           "--header-insertion=never"
                                           "--header-insertion-decorators=0"
                                           "--query-driver=**"))))

;; non-standard file extension
(add-to-list 'auto-mode-alist '("\\.inl\\'" . c++-ts-mode))

;; configure auto format
(with-eval-after-load 'apheleia
  (ff/ensure-apt-package "clang-format" "clang-format")
  (add-hook 'c++-ts-mode-hook 'apheleia-mode)
  (add-hook 'c-ts-mode-hook 'apheleia-mode))

;; -----------------------------------------------------------------------------------
;; CMake
(add-hook 'cmake-ts-mode-hook #'eglot-ensure)

(use-package cmake-ts-mode
  :straight (:type built-in)
  :preface
  ;; install system dependencies
  (ff/ensure-python-package "cmake-language-server" nil "cmake-language-server")
  :mode (("\\.cmake\\'" . cmake-ts-mode)
         ("CMakeLists\\.txt\\'" . cmake-ts-mode)))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;                              Debug with Bazel                              ;
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
(defun ff/bazel--runfiles-lib-path (project-dir bin-path)
  "Compute LD_LIBRARY_PATH from the runfiles tree of a Bazel binary.
PROJECT-DIR is the workspace root, BIN-PATH is the relative path
under bazel-bin/ (e.g. \"drain/aosbag/tests/unit_tests_aosbag\").
Returns a colon-separated string of directories containing .so files."
  (let* ((runfiles-dir (expand-file-name
                        (concat "bazel-bin/" bin-path ".runfiles/_main")
                        project-dir))
         (output (string-trim
                  (shell-command-to-string
                   (format "find %s -name '*.so' -exec dirname {} \\; 2>/dev/null | sort -u | tr '\\n' ':'"
                           (shell-quote-argument runfiles-dir))))))
    (string-trim-right output ":")))

(defun ff/bazel--workspace-root ()
  "Return the enclosing Bazel workspace root or signal a user error."
  (let ((root (locate-dominating-file default-directory "MODULE.bazel")))
    (unless root
      (user-error "Not inside a Bazel workspace (no MODULE.bazel)"))
    (expand-file-name root)))

(defun ff/bazel--debuggable-targets (project-dir query)
  "Return the cc_binary/cc_test labels of QUERY in PROJECT-DIR."
  (let ((output (string-trim
                 (shell-command-to-string
                  (format "cd %s && bazel query --keep_going %s 2>/dev/null"
                          (shell-quote-argument project-dir)
                          (shell-quote-argument query))))))
    (seq-remove (lambda (target) (string-suffix-p ".so" target))
                (split-string output "\n" t))))

(defun ff/bazel--dape-debug-target (project-dir target)
  "Build TARGET in PROJECT-DIR in debug mode and debug it with dape."
  (let* ((bin-path (replace-regexp-in-string
                    ":" "/"
                    (replace-regexp-in-string "^//" "" target)))
         (lib-path (ff/bazel--runfiles-lib-path project-dir bin-path))
         (env-args (unless (string-empty-p lib-path)
                     (list "-iex" (format "set environment LD_LIBRARY_PATH=%s" lib-path)))))
    (setq dape-command
          `(gdb command "gdb"
                command-args ("-i" "dap"
                              "-iex" ,(concat "set substitute-path /proc/self/cwd " project-dir)
                              ,@env-args)
                :program ,(expand-file-name (concat "bazel-bin/" bin-path) project-dir)
                :cwd ,project-dir
                compile ,(concat "cd " (shell-quote-argument project-dir)
                                 " && bazel build --compilation_mode=dbg " target)))
    (call-interactively #'dape)))

(defun ff/bazel-debug ()
  "Select a debuggable Bazel target and debug it with dape."
  (interactive)
  (let* ((project-dir (ff/bazel--workspace-root))
         (targets (ff/bazel--debuggable-targets project-dir "kind('cc_binary|cc_test', //...)")))
    (unless targets
      (user-error "No debuggable targets found"))
    (ff/bazel--dape-debug-target project-dir
                                 (completing-read "Bazel target: " targets nil t))))

(defun ff/bazel--package-dir (project-dir abs-file)
  "Return the directory of the Bazel package containing ABS-FILE.
Falls back to PROJECT-DIR."
  (or (locate-dominating-file (file-name-directory abs-file)
                              (lambda (dir)
                                (or (file-exists-p (expand-file-name "BUILD" dir))
                                    (file-exists-p (expand-file-name "BUILD.bazel" dir)))))
      project-dir))

(defun ff/bazel--package-label (project-dir pkg-dir)
  "Return the package path of PKG-DIR relative to PROJECT-DIR (\"\" for root)."
  (let ((pkg (file-relative-name pkg-dir project-dir)))
    (if (member pkg '("./" ".")) "" (directory-file-name pkg))))

(defun ff/bazel--file-label (project-dir relative-file)
  "Compute the Bazel label for RELATIVE-FILE within PROJECT-DIR.
Finds the nearest BUILD/BUILD.bazel to determine the package, then
returns a label like //pkg:path/to/file."
  (let* ((abs-file (expand-file-name relative-file project-dir))
         (pkg-dir (ff/bazel--package-dir project-dir abs-file)))
    (format "//%s:%s"
            (ff/bazel--package-label project-dir pkg-dir)
            (file-relative-name abs-file pkg-dir))))

(defun ff/bazel--rdeps-universe (project-dir relative-file)
  "Return a scoped universe pattern for rdeps queries.
Uses the Bazel package containing RELATIVE-FILE to avoid loading
unrelated broken packages.  Falls back to //... for root packages."
  (let* ((abs-file (expand-file-name relative-file project-dir))
         (pkg-label (ff/bazel--package-label
                     project-dir (ff/bazel--package-dir project-dir abs-file))))
    (if (string-empty-p pkg-label)
        "//..."
      (format "//%s/..." pkg-label))))

(defun ff/bazel-debug-current-file ()
  "Debug a Bazel target that depends on the current file."
  (interactive)
  (let* ((project-dir (ff/bazel--workspace-root))
         (relative-file (file-relative-name (buffer-file-name) project-dir))
         (label (ff/bazel--file-label project-dir relative-file))
         (universe (ff/bazel--rdeps-universe project-dir relative-file))
         (targets (ff/bazel--debuggable-targets
                   project-dir
                   (format "kind('cc_binary|cc_test', rdeps(%s, '%s'))" universe label))))
    (unless targets
      (user-error "No debuggable targets depend on %s" relative-file))
    (ff/bazel--dape-debug-target project-dir
                                 (if (cdr targets)
                                     (completing-read "Bazel target: " targets nil t)
                                   (car targets)))))

(provide 'ff-programming-cc)

;;; ff-programming-cc.el ends here
