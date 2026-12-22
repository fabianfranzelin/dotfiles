;;; ff-ai-assistant.el --- Setup AI assistant  -*- lexical-binding: t; -*-

;;; Commentary:
;; Setup ChaGPT and Copilot as AI assistant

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

(use-package agent-shell
  :preface
  ;; Add agent installation configs here
  (ff/ensure-npm-package "opencode-ai" "opencode")
  (ff/ensure-npm-package "@github/copilot" "copilot")
  :custom
  (agent-shell-preferred-agent-config 'opencode)
  (agent-shell-opencode-acp-command '("opencode2" "acp"))
  (agent-shell-goose-authentication
   (agent-shell-make-goose-authentication :none t))
  :config
  (setopt agent-shell-show-cost-indicator t)
  (setopt agent-shell-opencode-default-config-options
          `(("model" . ,(if (ff/work-machine-p)
                            "github-copilot/claude-opus-5.5"
                          "github-copilot/gpt-5-mini"))
            ("effort" . "high")
            ("mode" . "plan")))
  :bind (:map global-map
              ("C-x a a" . agent-shell)
              ("C-x a g" . agent-shell-goose-start-agent)
              ("C-x a o" . agent-shell-opencode-start-agent)))

(use-package agent-shell-tramp
  :straight (:host github :repo "junyi-hou/agent-shell-tramp")
  :after agent-shell
  :config
  (agent-shell-tramp-mode 1))

(use-package agent-shell-consult
  :straight (:host github :repo "Gleek/agent-shell-consult")
  :after (agent-shell consult)
  :custom
  (agent-shell-consult-session-agents '(agent-shell-opencode-make-agent-config))
  (agent-shell-consult-resume-commands '((opencode "opencode2" "--session")))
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
  :bind (:map global-map
              ("C-x a b" . agent-shell-consult)))

(use-package agent-review
  :straight (agent-review :type git :host github :repo "nineluj/agent-review")
  :bind (:map global-map
              ("C-c r" . agent-review)))

(provide 'ff-ai-assistant)

;;; ff-ai-assistant.el ends here
