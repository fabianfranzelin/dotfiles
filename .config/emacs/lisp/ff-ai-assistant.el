;;; ff-ai-assistant.el --- Setup AI assistant  -*- lexical-binding: t; -*-

;;; Commentary:
;; Setup Copilot code completion and agent-shell based coding agents
;; (OpenCode, GitHub Copilot, Goose).

;;; Code:

;; Indentation offsets reported to copilot; the default for emacs-lisp
;; depends on the length of the function name and cannot be set in
;; general.
(defvar ff/lisp-indent-offset 2)
(defvar ff/markdown-indent-offset 2)
(defvar ff/rst-indent-offset 2)
(defvar ff/bazel-indent-offset 4)

(use-package copilot
  :if (or (ff/work-machine-p) (ff/home-machine-p))
  :straight (:host github :repo "copilot-emacs/copilot.el" :files ("dist" "*.el"))
  :hook
  (python-ts-mode . copilot-mode)
  (c++-ts-mode . copilot-mode)
  (c-ts-mode . copilot-mode)
  (emacs-lisp-mode . copilot-mode)
  (markdown-ts-mode . copilot-mode)
  (rst-mode . copilot-mode)
  (bazel-mode . copilot-mode)
  :custom
  (copilot-max-char 100000000)
  :config
  (setf (alist-get 'emacs-lisp-mode copilot-indentation-alist) '(ff/lisp-indent-offset))
  (setf (alist-get 'lisp-mode copilot-indentation-alist) '(ff/lisp-indent-offset))
  (setf (alist-get 'markdown-ts-mode copilot-indentation-alist) '(ff/markdown-indent-offset))
  (setf (alist-get 'rst-mode copilot-indentation-alist) '(ff/rst-indent-offset))
  (setf (alist-get 'bazel-mode copilot-indentation-alist) '(ff/bazel-indent-offset))

  :bind (:map copilot-completion-map
              ("C-e" . copilot-accept-completion)))

(defvar ff/opencode-command "opencode2"
  "OpenCode executable used for ACP and for session resume commands.")

(defun ff/agent-shell-default-model ()
  "Return the default OpenCode model for this machine."
  (if (ff/work-machine-p)
      "github-copilot/claude-opus-5.5"
    "github-copilot/gpt-5-mini"))

(defun ff/agent-shell-dot-subdir (subdir)
  "Return SUBDIR for the current project below `user-emacs-directory'.
Keeps transcripts and screenshots out of the project tree, so
agent-shell does not touch the project's .gitignore."
  (let ((project (replace-regexp-in-string
                  "[/:]+" "-" (string-trim (agent-shell-cwd) "/" "/"))))
    (expand-file-name subdir
                      (locate-user-emacs-file (concat "agent-shell/" project)))))

(defun ff/agent-shell--remember-config-options (event)
  "Use the options changed in EVENT as defaults for new shells."
  (let ((options (seq-map (lambda (option)
                            (cons (map-elt option :id)
                                  (map-elt option :current-value)))
                          (map-nested-elt event '(:data :config-options)))))
    (pcase (map-elt (agent-shell-get-config (current-buffer)) :identifier)
      ('opencode (setq agent-shell-opencode-default-config-options options))
      ('copilot (when-let* ((model (map-elt options "model")))
                  (setq agent-shell-github-default-model-id model))))))

(defun ff/agent-shell--notify (buffer message)
  "Notify about MESSAGE from BUFFER unless it is visible in a focused frame."
  (unless (and (frame-focus-state) (get-buffer-window buffer 'visible))
    (require 'notifications)
    (notifications-notify :title (buffer-name buffer) :body message)))

(defun ff/agent-shell--subscribe ()
  "Subscribe the current agent shell to the events handled above."
  (let ((buffer (current-buffer)))
    (agent-shell-subscribe-to
     :shell-buffer buffer :event 'config-option-update
     :on-event (lambda (event)
                 (with-current-buffer buffer
                   (ff/agent-shell--remember-config-options event))))
    (agent-shell-subscribe-to
     :shell-buffer buffer :event 'turn-complete
     :on-event (lambda (_) (ff/agent-shell--notify buffer "Turn complete")))
    (agent-shell-subscribe-to
     :shell-buffer buffer :event 'permission-request
     :on-event (lambda (_) (ff/agent-shell--notify buffer "Permission requested")))))

(use-package agent-shell
  :preface
  ;; Add agent installation configs here; OpenCode (`ff/opencode-command')
  ;; is installed by its own installer into ~/.opencode/bin.
  (ff/ensure-npm-package "@github/copilot" "copilot")
  :hook (agent-shell-mode . ff/agent-shell--subscribe)
  :custom
  (agent-shell-preferred-agent-config 'opencode)
  (agent-shell-opencode-acp-command (list ff/opencode-command "acp"))
  (agent-shell-opencode-default-config-options
   `(("model" . ,(ff/agent-shell-default-model))
     ("effort" . "high")
     ("mode" . "plan")))
  (agent-shell-show-cost-indicator t)
  (agent-shell-dot-subdir-function #'ff/agent-shell-dot-subdir)
  (agent-shell-display-action
   '((display-buffer-reuse-window display-buffer-in-side-window)
     (side . right) (slot . 0) (window-width . 0.4)))
  ;; Open files from the side window in a main window.
  (agent-shell-file-display-action
   '((display-buffer-reuse-window display-buffer-use-some-window)))
  (agent-shell-write-inhibit-minor-modes
   '(aggressive-indent-mode apheleia-mode copilot-mode))
  :bind (:prefix-map ff/agent-shell-map
         :prefix "C-c a"
         ("a" . agent-shell)
         ("t" . agent-shell-toggle)
         ("s" . agent-shell-send-dwim)
         ("f" . agent-shell-send-current-file)
         ("i" . agent-shell-send-clipboard-image)
         ("q" . agent-shell-quick-prompt)
         ("w" . agent-shell-new-worktree-shell)
         ("R" . agent-shell-restore-all-sessions)
         ("m" . agent-shell-help-menu)
         ("o" . agent-shell-opencode-start-agent)
         ("c" . agent-shell-github-start-copilot)
         ("g" . agent-shell-goose-start-agent)))

(use-package agent-shell-tramp
  :straight (:host github :repo "junyi-hou/agent-shell-tramp")
  :after agent-shell
  :config
  (agent-shell-tramp-mode 1))

(use-package agent-shell-consult
  :straight (:host github :repo "Gleek/agent-shell-consult")
  :after (agent-shell consult)
  :custom
  (agent-shell-consult-session-agents '(agent-shell-opencode-make-agent-config
                                        agent-shell-github-make-copilot-config))
  (agent-shell-consult-resume-commands `((opencode ,ff/opencode-command "--session")
                                         (copilot "copilot" "--resume")))
  :config
  (defvar ff/consult-source-agent-shell
    `( :name     "Agent Shell"
       :narrow   ?a
       :hidden   t
       :category buffer
       :face     consult-buffer
       :history  buffer-name-history
       :state    ,#'consult--buffer-state
       :items    ,(lambda () (mapcar #'buffer-name (agent-shell-buffers))))
    "Agent-shell buffers for `consult-buffer', narrowed with \"a\".")
  (add-to-list 'consult-buffer-sources 'ff/consult-source-agent-shell 'append)
  :bind (:map ff/agent-shell-map
              ("b" . agent-shell-consult)))

(use-package agent-review
  :straight (agent-review :type git :host github :repo "nineluj/agent-review")
  :bind (:map ff/agent-shell-map
              ("r" . agent-review)))

(provide 'ff-ai-assistant)

;;; ff-ai-assistant.el ends here
