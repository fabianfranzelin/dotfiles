;;; ff-shell-loader --- Setup shell loader package  -*- lexical-binding: t; -*-
;;; Commentary:

;;; The shell loader package is designed to open all available shells
;;; on the right hand side of the current window.  The terminals will be
;;; vertically stacked.

;;; Code:

(require 'cl-lib)

(defcustom ff/shell-vertical-alignment t
  "When non-nil, the terminals are aligned in a vertical manner on the right."
  :type 'boolean
  :group 'shell-loader)

(defun ff/is-buffer-visible (buffer-name)
  "Return non-nil when the buffer BUFFER-NAME is shown in a window."
  (and (get-buffer-window buffer-name) t))

(defun ff/read-last-command-from-shell-history ()
  "Read the last command that is listed in the shell's history file."
  (let* ((file-content (with-temp-buffer
                         (insert-file-contents (or (getenv "HISTFILE")
                                                   (expand-file-name "~/.zsh_history")))
                         (buffer-string)))
         (lines (split-string file-content "\n"))
         (second-last-line (car (last lines 2))))
    second-last-line))

(defun ff/toggle-shell-vertical-alignment ()
  "Toggle whether the alignment of shells is vertical or horizontal."
  (interactive)
  (if ff/shell-vertical-alignment
      (customize-set-variable 'ff/shell-vertical-alignment nil)
    (customize-set-variable 'ff/shell-vertical-alignment t)))

(defun ff/split-shell-window ()
  "Create a shell window according to the current alignment."
  (if ff/shell-vertical-alignment
      (split-window-below)
    (split-window-right))
  (other-window 1))

(defun ff/load-buffers (prefix)
  "Return the sorted names of all buffers whose name starts with PREFIX."
  (cl-sort (seq-filter (lambda (name) (string-prefix-p prefix name))
                       (mapcar #'buffer-name (buffer-list)))
           #'string-lessp :key #'downcase))

(defun ff/load-visible-buffers (buffer-list)
  "Return the sorted names of BUFFER-LIST that are visible."
  (cl-sort (seq-filter #'ff/is-buffer-visible buffer-list)
           #'string-lessp :key #'downcase))

(defun ff/split-main-window ()
  "Split the main window in the direction indicated by ff/shell-vertical-alignment."
  (let* ((new-window (split-window (frame-root-window) nil ff/shell-vertical-alignment))
         ;; take up one half of the frame size
         (size (/ (if ff/shell-vertical-alignment (window-width) (window-height)) 2)))
    ;; select the new window, so that callers fill it
    (select-window new-window)
    (enlarge-window size ff/shell-vertical-alignment)
    new-window))

(defun ff/open-windows (buffer-list)
  "Open windows of the given buffer list on the very right of the frame.
BUFFER-LIST: string list of buffer names"
  (ff/split-main-window)
  (while (> (length buffer-list) 1)
    ;; load the next buffer
    (switch-to-buffer (pop buffer-list))
    ;; and open a new window below the current one for the next buffer
    ;; in the list
    (if ff/shell-vertical-alignment (split-window-below) (split-window-right))
    (other-window 1))
  ;; there is one buffer remaining and one last window to be filled
  (switch-to-buffer (pop buffer-list))
  (balance-windows))

(defun ff/close-windows (buffer-list)
  "Close all windows that visualize buffers of the BUFFER-LIST.
BUFFER-LIST: string list of buffer names"
  (while (> (length buffer-list) 0)
    ;; switch to the next window and close it
    (delete-window (get-buffer-window (pop buffer-list))))
  (balance-windows))

(defun ff/toggle-windows-with-prefix (prefix start-cmd)
  "Toggle the visibility of buffers with the given prefix.
If none is available, START-CMD is executed in a new window.
PREFIX: start string of buffer name
START-CMD: list that is to be executed if no buffer with given prefix exists."
  (let* ((buffer-names (ff/load-buffers prefix))
         (visible-buffers (ff/load-visible-buffers buffer-names)))
    (cond ((= (length buffer-names) 0)
           ;; no buffers available -> create a new one
           (ff/make-windows-visible-with-prefix prefix)
           ;; initiate whatever is given by the user
           (eval start-cmd))
          ((> (length visible-buffers) 0)
           ;; close all windows
           (ff/close-windows visible-buffers))
          (t
           ;; make hidden windows visible
           (ff/open-windows buffer-names)))))

(defun ff/make-windows-visible-with-prefix (prefix)
  "Toggle the visibility of buffers with the given prefix.
If none is available, START-CMD is executed in a new window.
PREFIX: start string of buffer name"
  (let* ((buffer-names (ff/load-buffers prefix))
         (visible-buffers (ff/load-visible-buffers buffer-names)))
    (cond ((= (length buffer-names) 0)
           ;; no buffers available -> create a new one
           (ff/split-main-window))
          ((= (length visible-buffers) 0)
           (ff/open-windows buffer-names)
           (ff/split-shell-window))
          ((> (length visible-buffers) 0)
           ;; get the latest created vterm session
           (select-window (get-buffer-window (car (reverse visible-buffers))))
           (ff/split-shell-window)))
    (balance-windows)))

(provide 'ff-shell-loader)

;;; ff-shell-loader.el ends here
