;;; ff-spellcheck.el --- Spellchecker setup  -*- lexical-binding: t; -*-

;;; Commentary:
;; Initialize generic spell checker for any type of files.

;;; Code:

;; --------------------------------------------
;; Linting prose with proselint and codespell
;; --------------------------------------------
;; Prose linting is provided by native flymake backends (proselint and
;; codespell via flymake-collection).  The proselint backend of
;; flymake-collection does not support proselint >= 0.16, hence the
;; own backend `ff/flymake-proselint'.
(ff/ensure-python-package "proselint" nil "proselint")
(ff/ensure-python-package "codespell" nil "codespell")

(use-package flymake-collection
  :commands (flymake-collection-codespell))

(autoload 'ff/flymake-proselint "ff-flymake-proselint")

(defun ff/prose-flymake-english-p ()
  "Return non-nil when the current buffer's spell language is English.

`proselint' and `codespell' are English-only tools that ignore the
ispell/jinx/languagetool language entirely, so they must not run on
buffers detected as another language."
  (let ((lang (or (and (bound-and-true-p jinx-languages)
                       (stringp jinx-languages)
                       jinx-languages)
                  (bound-and-true-p ispell-local-dictionary)
                  (bound-and-true-p ispell-dictionary))))
    ;; When no language is known yet, default to enabling (English docs
    ;; are the common case and detection may not have run yet).
    (or (null lang)
        (and (stringp lang) (string-prefix-p "en" lang)))))

(defun ff/sync-prose-flymake (&rest _)
  "Enable English-only prose checkers only for English buffers.

Added to `ff/language-switched-hook' so the backends toggle whenever the
detected language changes."
  (when (derived-mode-p 'text-mode 'org-mode 'markdown-ts-mode 'rst-mode)
    (if (ff/prose-flymake-english-p)
        (progn
          (add-hook 'flymake-diagnostic-functions #'ff/flymake-proselint nil t)
          (add-hook 'flymake-diagnostic-functions #'flymake-collection-codespell nil t))
      (remove-hook 'flymake-diagnostic-functions #'ff/flymake-proselint t)
      (remove-hook 'flymake-diagnostic-functions #'flymake-collection-codespell t))
    (when (bound-and-true-p flymake-mode)
      (flymake-start))))

(defun ff/configure-prose-flymake ()
  "Enable native flymake prose checkers (proselint and codespell).

Only registers the English-only checkers when the buffer language is
English; see `ff/prose-flymake-english-p'.  Prose is checked less
eagerly than code, which keeps grammar checks out of the typing path."
  (setq-local flymake-no-changes-timeout 3)
  (ff/sync-prose-flymake)
  (flymake-mode 1))

;; Re-evaluate the English-only checkers whenever language detection
;; changes the active dictionary.
(add-hook 'ff/language-switched-hook #'ff/sync-prose-flymake)

;; ----------------------
;; On the fly spell check
;; ----------------------
(use-package jinx
  :preface
  (ff/ensure-apt-package "aspell" "aspell")
  (ff/ensure-apt-package "enchant-2" "enchant-2")
  (ff/ensure-apt-package "libenchant-2-dev" "/usr/include/enchant-2/enchant.h")
  (ff/ensure-apt-package "aspell-en" "/usr/lib/aspell/en_US.multi")
  (ff/ensure-apt-package "aspell-de" "/usr/lib/aspell/de_DE.multi")
  (ff/ensure-apt-package "aspell-es" "/usr/lib/aspell/es.multi")
  :hook
  (after-init . global-jinx-mode)
  :custom
  (jinx-save-languages nil)
  :bind
  (:map global-map
        ("M-$" . jinx-correct)
        ("C-M-$" . jinx-languages)))

(defvar ff/language-switched-hook nil
  "Hook run after `jinx-languages' changes and downstream dictionaries sync.")

(defvar-local ff/jinx-language-guessed nil
  "Non-nil when the language of the buffer has been detected.")

(with-eval-after-load 'jinx
  (defun ff/switch-dictionary (&optional _langs _global)
    "Sync ispell and flymake-languagetool with the current `jinx-languages'."
    (let ((dic jinx-languages))
      (when (and dic (stringp dic))
        (ispell-change-dictionary dic)
        (setq-local flymake-languagetool-language
                    (replace-regexp-in-string "_" "-" dic))
        (when (bound-and-true-p flymake-mode)
          (flymake-start))
        (run-hooks 'ff/language-switched-hook))))

  (advice-add 'jinx-languages :after #'ff/switch-dictionary))

;; ----------------------------------------------------
;; Auto-detect buffer language and configure jinx
;; ----------------------------------------------------
(use-package guess-language
  :after jinx
  :custom
  (guess-language-languages '(en de es))
  (guess-language-min-paragraph-length 20)
  (guess-language-langcodes
   '((en . ("en_US" nil "🇬🇧" "English"))
     (de . ("de_DE" nil "🇩🇪" "German"))
     (es . ("es"    nil "🇪🇸" "Spanish"))))
  :config
  (defun ff/guess-language-of-body ()
    "Detect language of the current buffer's prose content.
In `message-mode', narrow to the body so headers do not skew detection,
and exclude the signature block so a foreign-language signature does not
mislead detection."
    (save-restriction
      (let ((beg (point-min))
            (end (point-max)))
        (when (derived-mode-p 'message-mode)
          (save-excursion
            (goto-char (point-min))
            (when (search-forward mail-header-separator nil t)
              (setq beg (line-beginning-position 2))))
          (save-excursion
            (goto-char (point-max))
            (when (re-search-backward "^-- $" beg t)
              (setq end (point)))))
        (narrow-to-region beg end))
      (ignore-errors (guess-language-buffer))))

  (defun ff/jinx-guess-buffer-language ()
    "Detect buffer language and set `jinx-languages' accordingly."
    (interactive)
    (when (and (bound-and-true-p jinx-mode)
               (not (bound-and-true-p ff/jinx-language-guessed)))
      (if (<= (buffer-size) 200)
          (when (called-interactively-p 'interactive)
            (message "[jinx-guess] Buffer too small (%d chars, need > 200) to detect language"
                     (buffer-size)))
        (condition-case err
            (let* ((lang (ff/guess-language-of-body))
                   (code (car (alist-get lang guess-language-langcodes))))
              (when code
                (setq-local jinx-languages code)
                (setq-local ff/jinx-language-guessed t)
                (jinx--load-dicts)
                (jinx--cleanup)
                (ff/switch-dictionary)))
          (error (message "[jinx-guess] %s" (error-message-string err)))))))

;; org, markdown, LaTeX and message buffers derive from `text-mode'.
  ;; `message-setup-hook' runs again once the reply body is inserted.
  (dolist (hook '(text-mode-hook
                  message-setup-hook))
    (add-hook hook #'ff/jinx-guess-buffer-language))
  :bind
  (:map global-map
        ("C-x 4 l" . ff/jinx-guess-buffer-language)))

;; --------------------------------------------------------
;; Static spell check with languagetool
;; --------------------------------------------------------

;; LanguageTool is downloaded on first use, see `ff/flymake-languagetool-load'.
(ff/ensure-apt-package "unzip" "unzip")

(defvar ff/langtool-version "6.6"
  "Version of LanguageTool.")
(defvar ff/langtool-name (format "LanguageTool-%s" ff/langtool-version)
  "Name of the LanguageTool archive (without extension).")
(defvar ff/langtool-url (format "https://languagetool.org/download/%s.zip" ff/langtool-name)
  "Download URL of LanguageTool.")
(defvar ff/langtool-extract-to (expand-file-name "language-tool" no-littering-var-directory)
  "Directory where LanguageTool is extracted to.")
(defvar ff/langtool-server
  (expand-file-name "languagetool-server.jar"
                    (expand-file-name ff/langtool-name ff/langtool-extract-to))
  "Path to the LanguageTool server jar.")

(defun ff/download-and-extract-zip-archive (url name extract-to expected-binary-file package-name)
  "Download and install zip archives.

URL: download URL
NAME: file name (without extension)
EXTRACT-TO: path where archive should be extracted
EXPECTED-BINARY-FILE: expected binary file in the extracted folder
PACKAGE-NAME: log message context"
  (let ((temporary-file (expand-file-name (concat name ".zip") temporary-file-directory)))
    (unless (file-directory-p extract-to) (make-directory extract-to t))
    (unless (file-exists-p expected-binary-file)
      (unless (file-exists-p temporary-file)
        (message "[%s] Downloading %s to %s" package-name name temporary-file)
        (url-copy-file url temporary-file))
      (message "[%s] Decompress %s to %s" package-name name extract-to)
      (unless (zerop (call-process "unzip" nil nil nil "-q" "-o" temporary-file "-d" extract-to))
        (error "[%s] Failed to extract %s" package-name temporary-file)))))

(defun ff/langtool-install ()
  "Download LanguageTool unless it is already installed."
  (interactive)
  (ff/download-and-extract-zip-archive ff/langtool-url
                                       ff/langtool-name
                                       ff/langtool-extract-to
                                       ff/langtool-server
                                       "langtool"))

(defun ff/flymake-languagetool-load ()
  "Install LanguageTool if needed and enable it in the current buffer."
  (interactive)
  (ff/langtool-install)
  (flymake-languagetool-maybe-load))

(defun ff/flymake-languagetool-unload ()
  "Disable LanguageTool in the current buffer."
  (interactive)
  (remove-hook 'flymake-diagnostic-functions #'flymake-languagetool--checker t))

(use-package flymake-languagetool
  :init
  ;; Local server started automatically from the downloaded jar.
  (setq flymake-languagetool-server-jar ff/langtool-server)
  ;; Spelling is handled by jinx; keep LanguageTool to grammar/style only.
  (setq flymake-languagetool-check-spelling nil)
  (setq flymake-languagetool-language "en-US")
  :bind
  (:map global-map
        ("C-x 4 L" . ff/flymake-languagetool-load)
        ("C-x 4 k" . ff/flymake-languagetool-unload)
        ("C-x 4 c" . flymake-languagetool-correct)
        ("C-x 4 p" . flymake-languagetool-correct-at-point)
        ("C-x 4 b" . flymake-show-buffer-diagnostics)))

(provide 'ff-spellcheck)

;;; ff-spellcheck.el ends here
