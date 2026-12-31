;;; init.el --- this file starts here  -*- lexical-binding: t; -*-

;;; Commentary:
;; inspired by https://github.com/daviwil/dotfiles/blob/master/Emacs.org
;; and https://git.sr.ht/~sirn/dotfiles/tree/217c239cf19b668deaccc40ad76c60ffbcfdad20/item/etc/emacs/packages

;;; Code:

;; -------------------------------------------------------------------
(require 'ff-common)
(require 'ff-core)
(require 'ff-vertical-completion)
(require 'ff-setup-vterm)
(require 'ff-ghostel)
(require 'ff-version-control)
(require 'ff-project-management)
(require 'ff-organize-life)
(require 'ff-worktime)
(require 'ff-programming-settings)
(require 'ff-spellcheck)
(require 'ff-write-documents)
(require 'ff-ai-assistant)
(require 'ff-multimedia)
(require 'ff-messaging)
(require 'ff-setup-gui)
(require 'ff-direnv) ; keep last: enables envrc-global-mode
;; -------------------------------------------------------------------

(provide 'init)
;;; init.el ends here
