;;; Directory Local Variables
;;; For more information see (info "(emacs) Directory Variables")

((nil . ((compile-command . "cd docs && ./build.el")
         (eval . (pyvenv-deactivate))
         ;; Configure ;;;;;;;;;;;;;;;;;;;;;;;;;;;
         (eval . (defun run-command-recipe-ff/configure ()
                   (append
                    (when-let* ((project-dir (locate-dominating-file default-directory "configure")))
                      (list
                       (list :command-name "sh:configure"
                             :command-line "./configure"
                             :working-dir project-dir)
                       (list :command-name "sh:configure & install (skip Emacs and Qtile)"
                             :command-line "./configure -i --skip-emacs --skip-qtile"
                             :working-dir project-dir
                             :runner 'ff/run-command-runner-vterm)
                       (list :command-name "sh:generate git credentials"
                             :command-line "./configure --update-git-credentials"
                             :working-dir project-dir)))
                    (when-let* ((work-project-dir (expand-file-name "workspace/dotfiles-work" (getenv "HOME")))
                                (project-dir (locate-dominating-file default-directory "configure")))
                      (list
                       (list :command-name "sh:configure personal + work"
                             :command-line (format "./configure --overlay-dir %s" work-project-dir)
                             :working-dir project-dir))))))
         ;; Docs ;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
         (eval . (defun run-command-recipe-ff/docs ()
                   (append
                    (when-let* ((project-dir (locate-dominating-file default-directory ".git"))
                                (docs-dir (expand-file-name "docs" project-dir))
                                (build-script (expand-file-name "build.el" project-dir))
                                (publish-script (expand-file-name "publish.sh" project-dir))
                                (serve-script (expand-file-name "serve.el" project-dir)))
                      (list (list :command-name "sh:install npm dependencies"
                                  :command-line "npm install"
                                  :working-dir docs-dir)
                            (list :command-name "sh:build"
                                  :command-line "./build.el"
                                  :working-dir docs-dir)
                            (list :command-name "sh:publish"
                                  :command-line "./publish.sh"
                                  :working-dir docs-dir)
                            (list :command-name "sh:build and publish"
                                  :command-line "./build.el && ./publish.sh"
                                  :working-dir docs-dir)
                            (list :command-name "sh:serve"
                                  :command-line "./serve.el"
                                  :working-dir docs-dir)
                            (list :command-name "sh:build and serve"
                                  :command-line "./build.el && ./serve.el"
                                  :working-dir docs-dir))))))
         ;; Qtile ;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
         ;; Run the working copy of the config in a nested X server.
         ;; Press Ctrl+Shift inside the Xephyr window to grab the
         ;; keyboard, otherwise the outer Qtile catches the Super keys.
         (eval . (defun run-command-recipe-ff/qtile ()
                   (when-let* ((project-dir (locate-dominating-file default-directory ".config/qtile/config.py"))
                               (qtile-bin (expand-file-name "~/.cache/qtile/python/bin/qtile"))
                               ((file-executable-p qtile-bin))
                               ((executable-find "Xephyr")))
                     (list
                      (list :command-name "qtile:test config in Xephyr"
                            :command-line
                            (mapconcat
                             #'identity
                             (list
                              "d=9; while [ -e /tmp/.X11-unix/X$d ]; do d=$((d+1)); done;"
                              "Xephyr :$d -ac -br -resizeable -screen 1600x900 & xephyr_pid=$!;"
                              "trap 'kill $xephyr_pid 2>/dev/null' EXIT;"
                              "while [ ! -e /tmp/.X11-unix/X$d ]; do sleep 0.1; done;"
                              ;; QTILE_XEPHYR=1 makes Qtile log to stdout
                              (format "DISPLAY=:$d QTILE_XEPHYR=1 %s start -l INFO -c .config/qtile/config.py"
                                      qtile-bin))
                             " ")
                            :working-dir project-dir)))))
         (run-command-recipes . (run-command-recipe-ff/configure
                                 run-command-recipe-ff/docs
                                 run-command-recipe-ff/qtile))))
 (yaml-mode . ((eglot-workspace-configuration
                . (:yaml (:rules (:key-ordering nil
                                                :line-length nil)
                                 :schemas (:https://json.schemastore.org/github-action.json
                                           "/.github/workflows/.*"))))))
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
 ;;                 Docs                ;
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
 ("docs"
  . ((nil . ((compile-command . "cd docs && ./build.el")))))
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
 ;;                 Qtile               ;
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
 (".config/qtile"
  . ((nil . ((python-interpreter . "~/.cache/qtile/python/bin/python3")
             (python-shell-interpreter . "~/.cache/qtile/python/bin/ipython3"))))))
