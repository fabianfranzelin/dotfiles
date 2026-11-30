;;; ff-write-documents.el --- Latex setup and other document writing tools -*- lexical-binding: t; -*-

;;; Commentary:
;; All the configuration for writing documents.  This includes Latex,
;; Restructured text, regular text, org, Markdown, etc.

;;; Code:

;; -------------------------------------------------------------------
;; Simple text
;; -------------------------------------------------------------------
(defun ff/configure-text-mode ()
  "Configure text mode."
  (interactive)
  (set (make-local-variable 'completion-at-point-functions)
       '(cape-dabbrev
         cape-dict))
  (ff/configure-prose-flymake))

(add-hook 'text-mode-hook #'flymake-mode)
(add-hook 'text-mode-hook #'ff/configure-text-mode)

;; -------------------------------------------------------------------
;; Markdown
;; -------------------------------------------------------------------
(use-package markdown-ts-mode
  :straight (:type built-in)
  :mode
  ("\\.md\\'" . markdown-ts-mode)
  :hook
  (markdown-ts-mode . eglot-ensure)
  (markdown-ts-mode . ff/configure-prose-flymake)
  :init
  ;; Ensure correct grammar version (v0.4.1) is used; the built-in
  ;; markdown-ts-mode font-lock rules require nodes (e.g. pipe_table)
  ;; only available in v0.4.1+.
  (with-eval-after-load 'treesit
    (add-to-list 'treesit-language-source-alist
                 '(markdown "https://github.com/tree-sitter-grammars/tree-sitter-markdown"
                            "v0.4.1" "tree-sitter-markdown/src"))
    (add-to-list 'treesit-language-source-alist
                 '(markdown-inline "https://github.com/tree-sitter-grammars/tree-sitter-markdown"
                                   "v0.4.1" "tree-sitter-markdown-inline/src"))))

;; configure auto format
(with-eval-after-load 'apheleia
  (add-hook 'markdown-ts-mode-hook 'apheleia-mode)
  (setf (alist-get 'mdformat apheleia-formatters) '("mdformat" filepath))
  (setf (alist-get 'markdown-ts-mode apheleia-mode-alist) 'mdformat))

;; -------------------------------------------------------------------
;; RST mode
;; -------------------------------------------------------------------
(defun ff/configure-rst-mode ()
  "Configure rst mode."
  (interactive)
  ;; reStructuredText's syntax table makes '_' punctuation (it is used
  ;; for hyperlink targets).  That truncates identifiers like
  ;; A_B_C to "A" for `thing-at-point', which
  ;; breaks xref/dumb-jump on sphinx-needs requirement IDs.  Treat '_'
  ;; as a symbol constituent so the whole ID is captured.
  (modify-syntax-entry ?_ "_")
  (set (make-local-variable 'completion-at-point-functions)
       '(cape-dabbrev
         cape-dict))
  (ff/configure-prose-flymake))

(use-package rst
  :straight (:type built-in)
  :mode
  ("\\.rst\\'" . rst-mode)
  ("\\.rest\\'" . rst-mode)
  ("\\.inc\\'" . rst-mode)
  :hook
  (rst-mode . ff/configure-rst-mode)
  (rst-mode . eglot-ensure))

;; Check documentation
;; https://docs.esbon.io/en/release/lsp/reference/configuration.html#lsp-configuration
;; https://docs.esbon.io/en/esbonio-language-server-v0.16.4/lsp/getting-started.html?package-manager=conda
(with-eval-after-load 'eglot
  ;; Sphinx, rst-mode
  ;; make esbonio the default lsp server for rst-mode
  ;; currently only version 0.16.4 works
  (ff/ensure-python-package "esbonio" "0.16.4" "esbonio")

  (defclass eglot-esbonio (eglot-lsp-server) ()
    :documentation "Esbonio Language Server.")

  (cl-defmethod eglot-initialization-options ((server eglot-esbonio))
    "Passes the initializationOptions required to run the server."
    `(:sphinx (:confDir "${workspaceRoot}"
                        :buildDir "${workspaceRoot}/build"
                        :srcDir "${confDir}" )
              :server (:logLevel "debug" :enableLivePreview t :enableScrollSync t)))

  (add-to-list 'eglot-server-programs
               '(rst-mode . (eglot-esbonio "esbonio"))))

;; RST backend for org-export
(use-package ox-rst
  :after ox
  :demand t)

;; -------------------------------------------------------------------
;; Plantuml & Graphviz mode
;; -------------------------------------------------------------------
(ff/ensure-apt-package "graphviz" "dot")

(defvar ff/plantuml-version "1.2026.2"
  "Version number of the plantuml jar.")
(defvar ff/plantuml-jar
  (expand-file-name (format "plantuml/plantuml-%s.jar" ff/plantuml-version)
                    no-littering-var-directory)
  "Path to the plantuml jar.")
(defvar ff/plantuml-url
  (format "https://github.com/plantuml/plantuml/releases/download/v%s/%s"
          ff/plantuml-version (file-name-nondirectory ff/plantuml-jar))
  "URL to download plantuml from github.")
(defvar ff/plantuml-jar-args
  (list "-charset" "UTF-8" "-DRELATIVE_INCLUDE=\".\"" "-Djava.awt.headless=true")
  "Arguments passed to the plantuml jar.")

;; plantuml setup for org-babel
(setq org-plantuml-jar-path ff/plantuml-jar
      org-plantuml-args ff/plantuml-jar-args)

(defun ff/plantuml-install ()
  "Download the plantuml jar unless it is already installed.
Consider using (plantuml-download-jar) as alternative."
  (interactive)
  (unless (file-exists-p ff/plantuml-jar)
    (make-directory (file-name-directory ff/plantuml-jar) t)
    (message "[plantuml] Downloading to %s" ff/plantuml-jar)
    (url-copy-file ff/plantuml-url ff/plantuml-jar)))

(defun ff/plantuml-create-svg (source-filename)
  "Create an SVG from the plantuml file SOURCE-FILENAME."
  (interactive (list (buffer-file-name)))
  (message "Converting %s" source-filename)
  (if (zerop (apply #'call-process "java" nil nil nil
                    "-jar" plantuml-jar-path source-filename
                    (append plantuml-jar-args '("-tsvg"))))
      (message "Conversion succeeded.")
    (message "Conversion of %s failed." source-filename)))

(defun ff/plantuml-preview ()
  "First, delete the preview window if present, then compile puml file."
  (interactive)
  ;; delete current preview window if visible
  (when (get-buffer-window plantuml-preview-buffer)
    (delete-window (get-buffer-window plantuml-preview-buffer)))
  ;; run actual plantuml preview with 4=new frame setting
  (plantuml-preview 0))

(use-package plantuml-mode
  :mode
  (("\\.puml\\'" . plantuml-mode)
   ("\\.iuml\\'" . plantuml-mode)
   ("\\.uml\\'" . plantuml-mode))
  :config
  (ff/plantuml-install)
  (setq plantuml-jar-path ff/plantuml-jar
        plantuml-jar-args ff/plantuml-jar-args
        plantuml-default-exec-mode 'jar
        plantuml-indent-level 4)
  ;; remap preview to personal function; for some reason, bind does
  ;; not accept it
  (keymap-set plantuml-mode-map "<remap> <plantuml-preview>" #'ff/plantuml-preview)
  :bind
  (:map plantuml-mode-map
        ("C-c C-e" . ff/plantuml-create-svg)))

;; plantuml has no flymake backend, so this is the one place flycheck
;; is still used. Enable flycheck-mode locally for plantuml buffers.
(use-package flycheck-plantuml
  :after plantuml-mode
  :demand t
  :config
  (flycheck-plantuml-setup)
  :hook
  (plantuml-mode . flycheck-mode))

;; -------------------------------------------------------------------
;; Latex
;; -------------------------------------------------------------------
(defun ff/straight--auctex-compile ()
  "Compile auctex package after it is cloned.

This is actually related to straight that downloads the sources directly
from github where generated Emacs Lisp libraries are not checked in but
rather generated on the fly.  See for details
https://github.com/radian-software/straight.el/issues/240"
  (let* ((auctex-package-dir (expand-file-name "straight/repos/auctex" straight-base-dir))
         (autogen-file (expand-file-name "autogen.sh" auctex-package-dir))
         (commands `(,autogen-file "make")))
    (when (file-exists-p autogen-file)
      (set-file-modes autogen-file #o755)
      (ff/straight--package-compile "auctex" commands))))

(use-package auctex
  :straight (:pre-build (ff/straight--auctex-compile))
  :hook
  (LaTeX-mode . TeX-fold-mode)
  (LaTeX-mode . outline-minor-mode)
  (LaTeX-mode . TeX-source-correlate-mode)
  (latex-mode . flymake-mode)
  :config
  ;; Let auctex open pdf files with pdf-tools
  (setq TeX-view-program-selection '((output-pdf "PDF Tools"))
        TeX-source-correlate-start-server t)
  ;; enable synctex
  (setq LaTeX-command "latex -synctex=1")
  ;; revert the PDF buffer after the TeX compilation has finished.
  (add-hook 'TeX-after-compilation-finished-functions #'TeX-revert-document-buffer))

(use-package reftex
  :straight (:type built-in)
  :config
  (setq reftex-enable-partial-scans t)
  (setq reftex-use-multiple-selection-buffers t)
  (setq reftex-plug-into-AUCTeX t)
  (setq reftex-save-parse-info t)
  (setq reftex-use-external-file-finders t)
  (setq reftex-external-file-finders
        '(("tex" . "kpsewhich -format=.tex %f")
          ("bib" . "kpsewhich -format=.bib %f")))
  :hook
  ;; Set index on document
  (reftex-mode . imenu-add-menubar-index)
  (LaTeX-mode . turn-on-reftex)
  (latex-mode . turn-on-reftex)
  (LaTeX-mode . LaTeX-math-mode)
  (LaTeX-mode . TeX-PDF-mode))

;; emacs RefTeX
;; (setq reftex-ref-macro-prompt nil) ; skips picking the reference style
(with-eval-after-load 'reftex-vars
  (setq reftex-cite-format
        '((?\C-m . "\\cite[]{%l}")
          (?a . "\\citeauthor[]{%l}") ;; Franzelin
          (?f . "\\footcite[][]{%l}") ;; \footnote{[FR05]}
          (?t . "\\textcite[]{%l}")   ;; Franzelin [FR05] (without link)
          (?o . "\\citet[]{%l}")      ;; Franzelin [FR05] (with link)
          (?p . "\\parencite[]{%l}")  ;; [Franzelin, 2015] (without link)
          (?P . "\\citep[]{%l}")      ;; [Franzelin, 2015] (with link)
          (?n . "\\nocite{%l}"))))

(with-eval-after-load 'latex
  (TeX-add-style-hook
   "cleveref"
   (lambda ()
     (if (boundp 'reftex-ref-style-alist)
         (add-to-list
          'reftex-ref-style-alist
          '("Cleveref" "cleveref"
            (("\\cref" ?c) ("\\Cref" ?C) ("\\cpageref" ?d) ("\\Cpageref" ?D)))))
     (reftex-ref-style-activate "Cleveref")
     (TeX-add-symbols
      '("cref" TeX-arg-ref)
      '("Cref" TeX-arg-ref)
      '("cpageref" TeX-arg-ref)
      '("Cpageref" TeX-arg-ref)))))

;; Do not ask to save before compile
(setq compilation-ask-about-save nil)

;; Always scroll the compilation output buffer until the first error
;; appears
(setq compilation-scroll-output 'firsterror)

;; add make, scons and latexmk commands as tex build commands
(with-eval-after-load 'latex
  ;; define key for forward pdf search; C-Mouse 1 does the inverse
  ;; search in pdf buffers (pdf-view-mode)
  (keymap-set LaTeX-mode-map "C-c C-s" #'pdf-sync-forward-search)
  (add-to-list 'TeX-command-list
               '("Make" "make" TeX-run-TeX nil t :help "Runs make") t)
  (add-to-list 'TeX-command-list
               '("Scons" "scons" TeX-run-TeX nil t :help "Runs scons") t)
  (add-to-list 'TeX-command-list
               '("latexmk" "latexmk -pdf" TeX-run-TeX nil t :help "Runs latexmk") t))

;; -------------------------------------------------------------------
;; Org-ref: Citations, cross-references, glossaries and acronyms
;; -------------------------------------------------------------------
(use-package org-ref
  :after org
  ;; loading org-ref is slow; load it when Emacs is idle
  :defer 2
  :config
  (require 'org-ref-glossary)
  (defun ff/org-ref-glossary-dispatch (backend)
    "Dispatch glossary/acronym processing based on export BACKEND."
    (if (memq backend '(latex beamer))
        (progn
          (org-ref-glossary-before-parsing backend)
          (org-ref-acronyms-before-parsing backend))
      (condition-case nil
          (org-ref-acrossproc backend)
        (wrong-type-argument nil))))
  (add-hook 'org-export-before-parsing-functions #'ff/org-ref-glossary-dispatch))

;; -------------------------------------------------------------------
;; PDF-tools: Mainly used to display PDFs and to inverse and forward
;; jumps for Latex documents
;; -------------------------------------------------------------------
(defun ff/org-roam-capture-pdf-note ()
  "Capture a literature note for the page of the PDF in the current buffer."
  (interactive)
  ;; make sure that citar-org-roam-mode is enabled
  (citar-org-roam-mode)
  (when (derived-mode-p 'pdf-view-mode)
    (let ((file-name-pdf (buffer-file-name)))
      ;; check whether there is an entry in the bibliography that
      ;; links to this file
      (if-let* ((citekey (ff/find-citekey-for-pdf-file-name file-name-pdf)))
          ;; load a note with given citekey
          (progn
            (ff/citar-capture-org-roam-literature-note-for-entry citekey file-name-pdf (pdf-view-current-page)))
        ;; else: continue with a simple note
        (let* ((file-name-pdf (buffer-file-name))
               (file-name-pdf-relative (file-relative-name file-name-pdf (ff/citar-reference-notes-absolute-path)))
               (page (pdf-view-current-page))
               (author (read-string "Author: "))
               (title (read-string "Title: "))
               (citekey (read-string "Citation key: "))
               (bibtex-file (car citar-bibliography)))
          ;; write entry in global bibtex file
          (with-temp-buffer
            (goto-char (point-max))
            (insert (format "
@unpublished{%s,
  author = {%s},
  title  = {%s},
  file   = {:%s:PDF}
}" citekey author title (file-relative-name file-name-pdf (file-name-directory bibtex-file))))
            (write-region (point-min) (point-max) bibtex-file t))
          ;; then open org capture
          (ff/citar-capture-org-roam-literature-note-for-entry citekey file-name-pdf page))))))

(defun ff/org-roam-open-pdf-note ()
  "Open the literature note of the PDF in the current buffer."
  (interactive)
  ;; make sure that citar-org-roam-mode is enabled
  (citar-org-roam-mode)
  (when (derived-mode-p 'pdf-view-mode)
    (let* ((file-name-pdf (file-relative-name (buffer-file-name) (ff/citar-reference-notes-absolute-path)))
           (note-filename (expand-file-name (format "%s.org" (file-name-base file-name-pdf))
                                            (ff/citar-reference-notes-absolute-path))))
      (if (file-exists-p note-filename)
          (org-open-file note-filename)
        (ff/org-roam-capture-pdf-note)))))

(use-package pdf-tools
  :custom
  (pdf-view-display-size 'fit-width)
  :init
  ;; Load and activate pdf-tools on the first PDF file
  (pdf-loader-install t)
  :config
  (add-hook 'pdf-view-mode-hook #'pdf-isearch-minor-mode)
  (add-hook 'pdf-view-mode-hook #'pdf-sync-minor-mode)
  :bind
  (:map pdf-view-mode-map
        ("C-s" . isearch-forward)
        ("c c" . ff/org-roam-capture-pdf-note)
        ("c o" . ff/org-roam-open-pdf-note)
        ;; disable arrow keys, we are in Emacs
        ("<left>" . nil)
        ("<right>" . nil)
        ("<up>" . nil)
        ("<down>" . nil)))

;; restore positions of pdfs when reopened
(use-package pdf-view-restore
  :after pdf-tools
  :config
  (add-hook 'pdf-view-mode-hook 'pdf-view-restore-mode))

;; plantuml alternative
(use-package d2-mode
  :mode
  ("\\.d2\\'" . d2-mode)
  :config
  (setq d2-flags (list "--layout" "elk" "--theme" "200"))
  (define-advice d2-compile
      (:before (&rest _) setup) (save-buffer)))

(provide 'ff-write-documents)

;;; ff-write-documents.el ends here
