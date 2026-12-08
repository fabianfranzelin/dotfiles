;;; ff-ztree-mark.el --- Mark entries in ztree-diff and act on them  -*- lexical-binding: t; -*-

;;; Commentary:
;; ztree has no marking support.  This adds dired-like marks to
;; `ztreediff-mode' buffers.  Marks are keyed by the node's relative
;; path and side, so they survive buffer refreshes, copies, deletes and
;; rescans.  The batch commands fall back to the entry at point when
;; nothing is marked.

;;; Code:

(require 'cl-lib)
(require 'diff)
(require 'ztree-view)
(require 'ztree-diff)

(defface ff-ztree-marked '((t :inherit dired-marked))
  "Face for marked entries in ztree-diff buffers."
  :group 'ztree)

(defvar-local ff-ztree--marks nil
  "Alist of marks: ((RELATIVE-PATH . SIDE) . NODE).")

(defvar-local ff-ztree--overlays nil)

;;;; Node helpers

(defun ff-ztree--relpath (node)
  "Return NODE's path relative to the diff root."
  (let (parts)
    (while (ztree-diff-node-parent node)
      (push (ztree-diff-node-short-name node) parts)
      (setq node (ztree-diff-node-parent node)))
    (mapconcat #'identity parts "/")))

(defun ff-ztree--key (node side)
  (cons (ff-ztree--relpath node) side))

(defun ff-ztree--path (node side)
  "Return NODE's file on SIDE, or on the only side it exists."
  (pcase (ztree-diff-node-side node)
    ('left (ztree-diff-node-left-path node))
    ('right (ztree-diff-node-right-path node))
    (_ (if (eq side 'right)
           (ztree-diff-node-right-path node)
         (ztree-diff-node-left-path node)))))

(defun ff-ztree--visible-nodes ()
  "Return a list of (LINE . NODE) for the nodes shown in the buffer."
  (let (res)
    (when ztree-line-to-node-table
      (maphash (lambda (line node) (push (cons line node) res))
               ztree-line-to-node-table))
    (sort res (lambda (a b) (< (car a) (car b))))))

;;;; Display

(defun ff-ztree--refresh-overlays (&rest _)
  "Redraw mark overlays in the current ztree-diff buffer."
  (when (bound-and-true-p ztreediff-mode)
    (mapc #'delete-overlay ff-ztree--overlays)
    (setq ff-ztree--overlays nil)
    (when ff-ztree--marks
      (let ((center (/ (window-width) 2)))
        (save-excursion
          (pcase-dolist (`(,line . ,node) (ff-ztree--visible-nodes))
            (dolist (side '(left right))
              (when (assoc (ff-ztree--key node side) ff-ztree--marks)
                (goto-char (point-min))
                (forward-line (1- line))
                (let* ((bol (line-beginning-position))
                       (eol (line-end-position))
                       (beg (if (eq side 'left) bol (min eol (+ bol center 1))))
                       (end (if (eq side 'left) (min eol (+ bol center)) eol))
                       (ov (make-overlay beg end)))
                  (overlay-put ov 'face 'ff-ztree-marked)
                  (overlay-put ov 'priority 10)
                  (push ov ff-ztree--overlays))))))))))

(advice-add 'ztree-refresh-buffer :after #'ff-ztree--refresh-overlays)

;;;; Marking commands

(defun ff-ztree--set-mark (node side mark)
  (let ((key (ff-ztree--key node side)))
    (setq ff-ztree--marks (assoc-delete-all key ff-ztree--marks))
    (when (and mark (ztree-diff-node-parent node)) ; never mark the root
      (push (cons key node) ff-ztree--marks))))

(defun ff-ztree--mark-at-point (mark)
  (let ((found (ztree-find-node-at-point)))
    (when found
      (ff-ztree--set-mark (car found) (cdr found) mark)
      (ff-ztree--refresh-overlays))
    (ztree-next-line 1)))

(defun ff-ztree-mark ()
  "Mark the entry at point (on the current side) and move down."
  (interactive)
  (ff-ztree--mark-at-point t))

(defun ff-ztree-unmark ()
  "Unmark the entry at point and move down."
  (interactive)
  (ff-ztree--mark-at-point nil))

(defun ff-ztree-unmark-all ()
  "Remove all marks."
  (interactive)
  (setq ff-ztree--marks nil)
  (ff-ztree--refresh-overlays))

(defun ff-ztree--current-side ()
  (or (cdr (ztree-find-node-at-point)) 'left))

(defun ff-ztree-toggle-marks ()
  "Toggle marks of all visible entries on the current side."
  (interactive)
  (let ((side (ff-ztree--current-side)))
    (pcase-dolist (`(,_ . ,node) (ff-ztree--visible-nodes))
      (ff-ztree--set-mark node side
                          (not (assoc (ff-ztree--key node side) ff-ztree--marks)))))
  (ff-ztree--refresh-overlays))

(defun ff-ztree-mark-regexp (regexp)
  "Mark visible entries whose name matches REGEXP, on the current side."
  (interactive "sMark entries (regexp): ")
  (let ((side (ff-ztree--current-side))
        (n 0))
    (pcase-dolist (`(,_ . ,node) (ff-ztree--visible-nodes))
      (when (string-match-p regexp (ztree-diff-node-short-name node))
        (ff-ztree--set-mark node side t)
        (cl-incf n)))
    (ff-ztree--refresh-overlays)
    (message "Marked %d entries" n)))

(defun ff-ztree-mark-different ()
  "Mark visible files that differ or exist on one side only."
  (interactive)
  (let ((side (ff-ztree--current-side))
        (n 0))
    (pcase-dolist (`(,_ . ,node) (ff-ztree--visible-nodes))
      (when (and (memq (ztree-diff-node-different node) '(diff new))
                 (not (ztree-diff-node-is-directory node)))
        (ff-ztree--set-mark node side t)
        (cl-incf n)))
    (ff-ztree--refresh-overlays)
    (message "Marked %d entries" n)))

;;;; Batch actions

(defun ff-ztree--targets ()
  "Return the marked (NODE . SIDE) pairs, or the entry at point."
  (if ff-ztree--marks
      ;; Deepest entries first, so children are handled before their parents.
      (sort (mapcar (lambda (m) (cons (cdr m) (cdar m))) ff-ztree--marks)
            (lambda (a b) (string> (ff-ztree--relpath (car a))
                                   (ff-ztree--relpath (car b)))))
    (let ((found (ztree-find-node-at-point)))
      (and found (list found)))))

(defun ff-ztree--line-of (node)
  (cl-loop for (line . n) in (ff-ztree--visible-nodes)
           when (eq n node) return line))

(defun ff-ztree--run (command verb)
  "Run ztree COMMAND for every target, confirming once with VERB."
  (let ((targets (ff-ztree--targets)))
    (cond
     ((null targets) (user-error "No entry at point"))
     ((and (null ff-ztree--marks) (= (length targets) 1))
      (call-interactively command))
     ((yes-or-no-p (format "%s %d marked entries? " verb (length targets)))
      (pcase-dolist (`(,node . ,side) targets)
        (let ((line (ff-ztree--line-of node)))
          (when line
            (goto-char (point-min))
            (forward-line (1- line)))
          ;; Make the ztree command see this node and side, and skip its
          ;; per-entry confirmation.
          (cl-letf (((symbol-function 'ztree-find-node-at-point)
                     (lambda () (cons node side)))
                    ((symbol-function 'yes-or-no-p) (lambda (&rest _) t)))
            (with-demoted-errors "ztree: %S"
              (funcall command)))))
      (ff-ztree-unmark-all)))))

(defun ff-ztree-copy ()
  "Copy marked entries (or the one at point) to the other side."
  (interactive)
  (ff-ztree--run #'ztree-diff-copy "Copy"))

(defun ff-ztree-delete ()
  "Delete marked entries (or the one at point) on their marked side."
  (interactive)
  (ff-ztree--run #'ztree-diff-delete-file "Delete"))

(defun ff-ztree-rescan ()
  "Rescan marked entries (or the one at point)."
  (interactive)
  (if ff-ztree--marks
      (let ((targets (ff-ztree--targets)))
        (dolist (target targets)
          (ztree-diff-do-partial-rescan (car target)))
        (message "Rescanned %d entries" (length targets)))
    (call-interactively #'ztree-diff-partial-rescan)))

(defun ff-ztree-diff ()
  "Show a unified diff of all marked file pairs in one buffer.
Without marks, behave like `ztree-diff-simple-diff-files'."
  (interactive)
  (if (null ff-ztree--marks)
      (call-interactively #'ztree-diff-simple-diff-files)
    (let ((buf (get-buffer-create "*ztree-marked-diff*"))
          (pairs (cl-remove-duplicates
                  (cl-loop for (node . _) in (reverse (ff-ztree--targets))
                           for l = (ztree-diff-node-left-path node)
                           for r = (ztree-diff-node-right-path node)
                           when (and l r (not (file-directory-p l)))
                           collect (cons l r))
                  :test #'equal)))
      (unless pairs
        (user-error "No marked file exists on both sides"))
      (with-current-buffer buf
        (let ((inhibit-read-only t))
          (erase-buffer)
          (pcase-dolist (`(,l . ,r) pairs)
            (apply #'call-process diff-command nil t nil
                   (append (ensure-list diff-switches) (list l r)))))
        (diff-mode)
        (goto-char (point-min)))
      (let ((split-width-threshold nil))
        (display-buffer buf)))))

(defun ff-ztree-dired ()
  "Open the marked files (or the one at point) in a dired buffer."
  (interactive)
  (let ((files (delete-dups
                (cl-loop for (node . side) in (ff-ztree--targets)
                         for path = (ff-ztree--path node side)
                         when (and path (file-exists-p path))
                         collect (directory-file-name path)))))
    (unless files
      (user-error "No existing files to show"))
    (let ((root (file-name-directory
                 (cl-reduce #'fill-common-string-prefix files))))
      (dired-other-window (cons root files)))))

(provide 'ff-ztree-mark)

;;; ff-ztree-mark.el ends here
