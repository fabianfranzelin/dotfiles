;;; ff-worktime.el --- Working time tracking with Org clocking -*- lexical-binding: t; -*-
;;; Commentary:
;; Clock working time into a single Org file organised as
;;
;;   * YEAR                       (yearly report: one row per month)
;;   ** KW NN (dd.mm.–dd.mm.)     (weekly report: one row per weekday)
;;   *** YYYY-MM-DD Day           (LOGBOOK with CLOCK lines)
;;
;; Years and weeks are sorted with the newest on top, days ascending.
;;
;; Every day with clocked time gets the break of the year (DAILY_BREAK
;; property) subtracted, unless its BREAK property says otherwise.  Days tagged
;; :holiday: or :vacation: are credited with the daily target of the
;; year (DAILY_TARGET property).  Vacation on a holiday or a
;; weekend is not counted.  Vacation on `ff/worktime-half-vacation-days'
;; (24 and 31 December) counts as half a vacation day each, and booking
;; one of them books the others of that year too.  The reports are
;; dynamic `org-clocktable' blocks using `ff/worktime-clocktable-formatter'.
;;
;; The year heading may carry the properties OPENING_DATE (YYYY-MM-DD,
;; default 1 January) and OPENING_BALANCE (signed H:MM).  Days before
;; the opening date are left out of the reports, and no headings are
;; created for them; generated ones are deleted.  The balance is the
;; offset of the year's balance.  Without OPENING_BALANCE, the closing
;; balance of the previous year is carried over.  Set both with
;; `ff/worktime-set-opening'.
;;
;; The year heading also carries DAILY_TARGET and DAILY_BREAK (H:MM or
;; hours) and VACATION_ENTITLEMENT (days per year).  A year without them uses the
;; values of the latest earlier year; new year headings get them copied.
;; OPENING_VACATION (days, e.g. 12.5) is the number of vacation days left
;; on the opening date.  Without it, the days left at the end of the
;; previous year plus the entitlement of the year are available.  Booking
;; more vacation than is left is rejected.
;;
;; The public holidays come from `ff/worktime-holiday-regions', selected
;; by the HOLIDAY_REGION property (e.g. DE-BW) in the property drawer at
;; the top of the file.  A year heading may override it.

;;; Code:
(require 'cl-lib)
(require 'seq)
(require 'org)
(require 'org-clock)
(require 'org-duration)
(require 'calendar)
(require 'holidays)
(require 'subr-x)

(defvar displayed-month)
(defvar displayed-year)

(defgroup ff-worktime nil
  "Working time tracking based on Org clocking."
  :group 'org-clock)

(defcustom ff/worktime-file "notes/journal/clocking.org"
  "Org file holding the working time records.
A relative file name is resolved against the current `org-directory',
so the file follows `ff/org-switch-directory'."
  :type 'file)

(defcustom ff/worktime-holiday-regions
  '(("DE-BW"
     (holiday-fixed 1 1 "Neujahr")
     (holiday-fixed 1 6 "Heilige Drei Könige")
     (holiday-easter-etc -2 "Karfreitag")
     (holiday-easter-etc 1 "Ostermontag")
     (holiday-fixed 5 1 "Tag der Arbeit")
     (holiday-easter-etc 39 "Christi Himmelfahrt")
     (holiday-easter-etc 50 "Pfingstmontag")
     (holiday-easter-etc 60 "Fronleichnam")
     (holiday-fixed 10 3 "Tag der Deutschen Einheit")
     (holiday-fixed 11 1 "Allerheiligen")
     (holiday-fixed 12 25 "1. Weihnachtstag")
     (holiday-fixed 12 26 "2. Weihnachtstag")))
  "Public holidays per region, an alist (REGION . HOLIDAYS).
REGION is an ISO 3166-2 code such as \"DE-BW\", selected by the
HOLIDAY_REGION property of the worktime file or a year heading.
HOLIDAYS are in `calendar-holidays' format."
  :type '(alist :key-type string :value-type sexp))

(defcustom ff/worktime-half-vacation-days '((12 . 24) (12 . 31))
  "Days, as (MONTH . DAY), on which vacation counts as half a vacation day.
The day is still credited with the full daily target.  Booking vacation
on one of these days books all of them in the same year."
  :type '(alist :key-type integer :value-type integer))

;; -------------------------------------------------------------------
;; Dates and durations
;; -------------------------------------------------------------------
(defun ff/worktime--time (date &optional hour minute)
  "Return a time value for DATE (\"YYYY-MM-DD\") at HOUR:MINUTE (default noon)."
  (let ((d (mapcar #'string-to-number (split-string date "-"))))
    (encode-time (list 0 (or minute 0) (or hour 12)
                       (nth 2 d) (nth 1 d) (nth 0 d) nil -1 nil))))

(defun ff/worktime--format (time &optional format)
  "Format TIME with FORMAT (default \"%Y-%m-%d\") in the C locale."
  (let ((system-time-locale "C"))
    (format-time-string (or format "%Y-%m-%d") time)))

(defun ff/worktime--today ()
  "Return today's date as \"YYYY-MM-DD\"."
  (ff/worktime--format nil))

(defun ff/worktime--add-days (date n)
  "Return DATE shifted by N days."
  (ff/worktime--format (time-add (ff/worktime--time date) (* n 86400))))

(defun ff/worktime--weekday (date)
  "Return the ISO weekday of DATE (1 = Monday)."
  (string-to-number (ff/worktime--format (ff/worktime--time date) "%u")))

(defun ff/worktime--workday-p (date)
  "Return non-nil if DATE is Monday to Friday."
  (<= (ff/worktime--weekday date) 5))

(defun ff/worktime--year (date)
  "Return the year of DATE as a number."
  (string-to-number (substring date 0 4)))

(defun ff/worktime--week-start (date)
  "Return the Monday of the ISO week containing DATE."
  (ff/worktime--add-days date (- 1 (ff/worktime--weekday date))))

(defun ff/worktime--year-prop (year prop)
  "Return PROP of the heading of YEAR, else of the latest earlier year with it."
  (let ((y year) v)
    (while (and y (not v))
      (setq v (when-let* ((pos (ff/worktime--find-year y)))
                (org-entry-get pos prop)))
      (unless v (setq y (ff/worktime--previous-year y))))
    (and v (string-trim v))))

(defun ff/worktime--year-duration (year prop)
  "Return the duration property PROP of YEAR in minutes, see `--year-prop'."
  (let ((v (ff/worktime--year-prop year prop)))
    (cond ((null v)
           (user-error "No %s for %d or an earlier year" prop year))
          ((string-match-p "\\`[0-9]+\\(?:\\.[0-9]+\\)?\\'" v)
           (round (* 60 (string-to-number v))))
          ((org-duration-p v) (round (org-duration-to-minutes v)))
          (t (user-error "Invalid %s %S of %d, expected H:MM or hours"
                         prop v year)))))

(defun ff/worktime--target (year)
  "Return the daily target of YEAR in minutes (DAILY_TARGET property)."
  (ff/worktime--year-duration year "DAILY_TARGET"))

(defun ff/worktime--break (year)
  "Return the default daily break of YEAR in minutes (DAILY_BREAK property)."
  (ff/worktime--year-duration year "DAILY_BREAK"))

(defun ff/worktime--hm (minutes &optional signed)
  "Format MINUTES as H:MM.  Zero is blank unless SIGNED, which adds a sign."
  (if (and (not signed) (zerop minutes))
      ""
    (format "%s%d:%02d"
            (cond ((< minutes 0) "-") (signed "+") (t ""))
            (/ (abs minutes) 60) (% (abs minutes) 60))))

(defun ff/worktime--read-time (prompt)
  "Read a time of day with PROMPT and return it as \"HH:MM\"."
  (let ((s (read-string prompt)))
    (unless (string-match "\\`\\([0-9]\\{1,2\\}\\):\\([0-9]\\{2\\}\\)\\'" s)
      (user-error "Invalid time: %s" s))
    (format "%02d:%s" (string-to-number (match-string 1 s)) (match-string 2 s))))

(defun ff/worktime--read-duration (prompt default)
  "Read an H:MM duration with PROMPT and DEFAULT."
  (let ((s (read-string prompt default)))
    (unless (org-duration-p s) (user-error "Invalid duration: %s" s))
    s))

(defun ff/worktime--holiday-region (year)
  "Return the HOLIDAY_REGION of YEAR.
It is taken from the year heading, else from the file level."
  (let ((v (org-entry-get (or (ff/worktime--find-year year) (point-min))
                          "HOLIDAY_REGION" t)))
    (unless v
      (user-error "No HOLIDAY_REGION for %d; set it in the property drawer at the top of %s"
                  year (ff/worktime--file)))
    (string-trim v)))

(defun ff/worktime--holiday-defs (year)
  "Return the holiday definitions of the HOLIDAY_REGION of YEAR."
  (let ((region (ff/worktime--holiday-region year)))
    (or (cdr (assoc region ff/worktime-holiday-regions))
        (user-error "Unknown HOLIDAY_REGION %S of %d, known: %s" region year
                    (mapconcat #'car ff/worktime-holiday-regions ", ")))))

(defun ff/worktime--holidays (year)
  "Return an alist (DATE . NAME) of the public holidays in YEAR."
  (let ((calendar-holidays (ff/worktime--holiday-defs year))
        res)
    (dolist (m '(2 5 8 11))
      (let ((displayed-month m)
            (displayed-year year))
        (dolist (h (calendar-holiday-list))
          (let ((d (car h)))
            (when (= (nth 2 d) year)
              (push (cons (format "%04d-%02d-%02d" (nth 2 d) (nth 0 d) (nth 1 d))
                          (substring-no-properties (cadr h)))
                    res))))))
    (sort (delete-dups res) (lambda (a b) (string< (car a) (car b))))))

(defun ff/worktime--half-vacation-dates (year)
  "Return the dates of `ff/worktime-half-vacation-days' in YEAR."
  (mapcar (lambda (md) (format "%04d-%02d-%02d" year (car md) (cdr md)))
          ff/worktime-half-vacation-days))

(defun ff/worktime--vacation-share (date)
  "Return the vacation days used by vacation on DATE (0.5 or 1)."
  (if (member date (ff/worktime--half-vacation-dates (ff/worktime--year date)))
      0.5
    1))

;; -------------------------------------------------------------------
;; Point preservation
;; -------------------------------------------------------------------
(defun ff/worktime--dblock-offset ()
  "Return (BEGIN . OFFSET) if the line at point is inside a dynamic block.
BEGIN is the start of the #+BEGIN: line, OFFSET the number of lines from
there to point, or `end' on the #+END: line."
  (save-excursion
    (beginning-of-line)
    (let ((case-fold-search t)
          (bol (point)))
      (unless (looking-at "[ \t]*#\\+BEGIN:")
        (let ((on-end (looking-at "[ \t]*#\\+END:")))
          (when (and (re-search-backward "^[ \t]*#\\+\\(BEGIN\\|END\\):" nil t)
                     (string-equal-ignore-case (match-string 1) "BEGIN"))
            (cons (point) (if on-end 'end (count-lines (point) bol)))))))))

(defun ff/worktime--save-pos (pos)
  "Return a record of POS that survives edits and report updates.
Inside a dynamic block, whose content is replaced on update, POS is
kept as line and column relative to the block."
  (save-excursion
    (goto-char pos)
    (let ((col (current-column)))
      (if-let* ((block (ff/worktime--dblock-offset)))
          (list 'block (copy-marker (car block) t) (cdr block) col)
        (list 'marker (copy-marker pos))))))

(defun ff/worktime--restore-pos (rec)
  "Return the position recorded in REC and release its marker."
  (pcase rec
    (`(marker ,m)
     (prog1 (marker-position m) (set-marker m nil)))
    (`(block ,m ,offset ,col)
     (prog1 (save-excursion
              (goto-char m)
              (let* ((case-fold-search t)
                     (end (save-excursion
                            (and (re-search-forward "^[ \t]*#\\+END:" nil t)
                                 (line-beginning-position)))))
                (if (eq offset 'end)
                    (when end (goto-char end))
                  (forward-line offset)
                  (when (and end (>= (point) end))
                    (goto-char end)
                    (forward-line -1)))
                (move-to-column col)
                (point)))
       (set-marker m nil)))))

(defun ff/worktime--keeping-point (fn)
  "Call FN, then restore point and the windows showing the current buffer.
Neither text inserted or deleted elsewhere nor updated reports move them."
  (let* ((buf (current-buffer))
         (pt (ff/worktime--save-pos (point)))
         (windows (mapcar (lambda (w)
                            (list w
                                  (ff/worktime--save-pos (window-point w))
                                  (ff/worktime--save-pos (window-start w))))
                          (get-buffer-window-list buf nil t))))
    (unwind-protect
        (funcall fn)
      (with-current-buffer buf
        (pcase-dolist (`(,w ,wp ,ws) windows)
          (let ((start (ff/worktime--restore-pos ws))
                (point (ff/worktime--restore-pos wp)))
            (when (window-live-p w)
              (set-window-start w start t)
              (set-window-point w point))))
        (goto-char (ff/worktime--restore-pos pt))))))

;; -------------------------------------------------------------------
;; Outline navigation (year -> week -> day)
;; -------------------------------------------------------------------
(defun ff/worktime--file ()
  "Return the absolute name of the worktime file."
  (expand-file-name ff/worktime-file org-directory))

(defun ff/worktime--ensure-file ()
  "Return the buffer visiting the worktime file.
Create the file if it does not exist, add a heading for the current
year (including its public holidays) if there is none and create the
missing weeks of the current year up to today."
  (let ((file (ff/worktime--file)))
    (unless (file-exists-p file)
      (make-directory (file-name-directory file) t)
      (with-temp-file file
        (insert ":PROPERTIES:\n:HOLIDAY_REGION: " (caar ff/worktime-holiday-regions)
                "\n:END:\n#+TITLE: Clocking\n\n"))
      (message "Created clocking file %s" file))
    (let ((buf (find-file-noselect file)))
      (with-current-buffer buf
        (unless (derived-mode-p 'org-mode) (org-mode))
        (ff/worktime--keeping-point
         (lambda ()
           (save-restriction
             (widen)
             (let ((year (ff/worktime--year (ff/worktime--today)))
                   (inhibit-read-only t)
                   changed)
               (unless (ff/worktime--find-year year)
                 (ff/worktime--goto-year year)
                 (setq changed t))
               (when (ff/worktime--ensure-weeks year)
                 (setq changed t))
               (when changed (save-buffer)))))))
      buf)))

(defmacro ff/worktime--with-file (&rest body)
  "Run BODY in the widened buffer visiting the worktime file.
The buffer is modified even if it is read-only (e.g. in `view-mode').
Point and the windows showing the buffer keep their positions."
  (declare (indent 0))
  `(with-current-buffer (ff/worktime--ensure-file)
     (let ((inhibit-read-only t))
       (ff/worktime--keeping-point
        (lambda ()
          (save-restriction
            (widen)
            ,@body))))))

(defun ff/worktime--block (kind scope)
  "Return a worktime clocktable block of KIND with SCOPE."
  (format "#+BEGIN: clocktable :scope %s :maxlevel 3 :tags t :properties (\"BREAK\") :formatter ff/worktime-clocktable-formatter :worktime %s\n#+END:\n"
          scope kind))

(defun ff/worktime--year-key ()
  "Return the year heading text at point, or nil."
  (let ((h (org-get-heading t t t t)))
    (and (string-match-p "\\`[0-9]\\{4\\}\\'" h) h)))

(defun ff/worktime--day-key ()
  "Return the date of the day heading at point, or nil."
  (let ((h (org-get-heading t t t t)))
    (and (string-match "\\`[0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\}" h)
         (match-string 0 h))))

(defun ff/worktime--after-heading (pos)
  "Return the position of the line after the heading at POS."
  (save-excursion (goto-char pos) (forward-line 1) (point)))

(defun ff/worktime--subtree-end (pos)
  "Return the end of the subtree whose heading is at POS."
  (save-excursion (goto-char pos) (org-end-of-subtree t t) (point)))

(defun ff/worktime--find-child (beg end level key getkey text &optional descending)
  "Find the heading of LEVEL between BEG and END whose GETKEY returns KEY.
If there is none, insert TEXT so that the headings stay sorted by key,
in descending order if DESCENDING is non-nil.
Return (POSITION . CREATED)."
  (goto-char beg)
  (let ((re (format "^%s " (regexp-quote (make-string level ?*))))
        (end (copy-marker end))
        found insert-pos)
    (while (and (not found) (not insert-pos) (re-search-forward re end t))
      (beginning-of-line)
      (let ((k (funcall getkey)))
        (cond ((null k))
              ((string= k key) (setq found (point)))
              ((if descending (string< k key) (string> k key))
               (setq insert-pos (point)))))
      (forward-line 1))
    (if found
        (cons found nil)
      (goto-char (or insert-pos end))
      (unless (bolp) (insert "\n"))
      (let ((pos (point)))
        (insert text)
        (cons pos t)))))

(defun ff/worktime--find-year (year)
  "Return the position of the heading of YEAR, or nil."
  (save-excursion
    (goto-char (point-min))
    (and (re-search-forward (format "^\\* %d[ \t]*$" year) nil t)
         (line-beginning-position))))

(defun ff/worktime--goto-year (year &optional no-import)
  "Go to the heading of YEAR, creating it if needed.
A new heading gets the public holidays of YEAR unless NO-IMPORT."
  (unless (ff/worktime--find-year year)
    ;; Fail before creating the heading, which would then lack its holidays.
    (ff/worktime--holiday-defs year))
  (let* ((key (number-to-string year))
         (res (ff/worktime--find-child
               (point-min) (point-max) 1 key #'ff/worktime--year-key
               (concat "* " key "\n" (ff/worktime--block 'year 'tree))
               t)))
    (when (cdr res)
      (dolist (prop '("DAILY_TARGET" "DAILY_BREAK" "VACATION_ENTITLEMENT"))
        (when-let* ((v (ff/worktime--year-prop year prop)))
          (org-entry-put (car res) prop v))))
    (if (or (not (cdr res)) no-import)
        (goto-char (car res))
      (ff/worktime--import-holidays-1 year)
      (goto-char (ff/worktime--find-year year)))))

(defun ff/worktime--week-title (start)
  "Return the heading title of the week starting on START."
  (let ((t0 (ff/worktime--time start)))
    (format "KW %s (%s–%s)"
            (ff/worktime--format t0 "%V")
            (ff/worktime--format t0 "%d.%m.")
            (ff/worktime--format (ff/worktime--time (ff/worktime--add-days start 6))
                                 "%d.%m."))))

(defun ff/worktime--goto-week (date)
  "Go to the week heading containing DATE, creating it if needed."
  (let ((ypos (ff/worktime--goto-year (ff/worktime--year date)))
        (start (ff/worktime--week-start date)))
    (goto-char
     (car (ff/worktime--find-child
           (ff/worktime--after-heading ypos) (ff/worktime--subtree-end ypos)
           2 start (lambda () (org-entry-get nil "WEEK_START"))
           (concat "** " (ff/worktime--week-title start) "\n"
                   ":PROPERTIES:\n:WEEK_START: " start "\n:END:\n"
                   (ff/worktime--block 'week 'subtree))
           t)))))

(defun ff/worktime--goto-day (date)
  "Go to the day heading of DATE, creating it if needed."
  (let ((wpos (ff/worktime--goto-week date)))
    (goto-char
     (car (ff/worktime--find-child
           (ff/worktime--after-heading wpos) (ff/worktime--subtree-end wpos)
           3 date #'ff/worktime--day-key
           (concat "*** " date " "
                   (ff/worktime--format (ff/worktime--time date) "%a") "\n"))))))

(defun ff/worktime--find-day (date)
  "Return the position of the day heading of DATE, or nil."
  (save-excursion
    (goto-char (point-min))
    (and (re-search-forward (format "^\\*\\*\\* +%s\\([ \t]\\|$\\)" (regexp-quote date))
                            nil t)
         (line-beginning-position))))

(defun ff/worktime--day-tags (date)
  "Return the local tags of the day heading of DATE without creating it."
  (when-let* ((pos (ff/worktime--find-day date)))
    (save-excursion (goto-char pos) (org-get-tags nil t))))

(defun ff/worktime--find-week (year start)
  "Return non-nil if YEAR has a week heading starting on START."
  (when-let* ((ypos (ff/worktime--find-year year)))
    (save-excursion
      (goto-char ypos)
      (re-search-forward (format "^[ \t]*:WEEK_START:[ \t]+%s[ \t]*$" (regexp-quote start))
                         (ff/worktime--subtree-end ypos) t))))

(defun ff/worktime--ensure-weeks (year &optional no-update)
  "Create the missing week headings of YEAR up to the current week.
Weeks before the OPENING_DATE of YEAR are not created.  Unless
NO-UPDATE, update the reports of the new weeks and of YEAR (if YEAR has
a daily target).  Return non-nil if a week was created."
  (let ((date (ff/worktime--creation-start year))
        (today (ff/worktime--today))
        created)
    (save-excursion
      (while (and (= (ff/worktime--year date) year) (not (string> date today)))
        (unless (ff/worktime--find-week year (ff/worktime--week-start date))
          (push (copy-marker (ff/worktime--goto-week date) t) created))
        (setq date (ff/worktime--add-days (ff/worktime--week-start date) 7)))
      (when (and created (not no-update) (ignore-errors (ff/worktime--target year)))
        (dolist (m created) (ff/worktime--update-block-at m))
        (ff/worktime--update-block-at (ff/worktime--find-year year))))
    (dolist (m created) (set-marker m nil))
    (and created t)))

(defun ff/worktime--sort-weeks (year)
  "Sort the week headings of YEAR in descending order.
Nothing happens if they are sorted already, as sorting rebuilds the
subtree and so loses the positions of point and markers in it."
  (when-let* ((ypos (ff/worktime--find-year year)))
    (save-excursion
      (goto-char ypos)
      (let (keys)
        (when (org-goto-first-child)
          (push (or (org-entry-get nil "WEEK_START") "") keys)
          (while (org-get-next-sibling)
            (push (or (org-entry-get nil "WEEK_START") "") keys)))
        (unless (seq-every-p #'identity
                             (cl-mapcar (lambda (later earlier) (not (string< earlier later)))
                                        keys (cdr keys)))
          (goto-char ypos)
          (org-sort-entries nil ?R nil nil "WEEK_START"))))))

(defun ff/worktime--mark-day (date tag &optional name)
  "Tag the day DATE with TAG and store NAME as HOLIDAY property."
  (ff/worktime--goto-day date)
  (org-toggle-tag tag 'on)
  (when name (org-entry-put nil "HOLIDAY" name)))

(defun ff/worktime--import-holidays-1 (year)
  "Create holiday headings for the public holidays of YEAR on weekdays.
Holidays before the OPENING_DATE of YEAR are skipped."
  (let ((start (ff/worktime--creation-start year)))
    (pcase-dolist (`(,date . ,name) (ff/worktime--holidays year))
      (when (and (ff/worktime--workday-p date) (not (string< date start)))
        (ff/worktime--mark-day date "holiday" name)))))

(defun ff/worktime--creation-start (year)
  "Return the first date of YEAR for which headings are created.
This is `ff/worktime--year-start', or 1 January if that is invalid."
  (or (ignore-errors (ff/worktime--year-start year))
      (format "%d-01-01" year)))

(defun ff/worktime--generated-p (kind)
  "Return non-nil if the heading at point is unchanged generated content.
KIND is `day' for a holiday or empty day, `week' for a week heading
with its report.  Headings with children never qualify."
  (let* ((title (org-get-heading t t t t))
         (tags (org-get-tags nil t))
         (body-beg (ff/worktime--after-heading (point)))
         (body-end (save-excursion (outline-next-heading) (point)))
         (body (buffer-substring-no-properties (min body-beg body-end) body-end))
         (drawer (lambda (prop)
                   (concat "\\`[ \t]*:PROPERTIES:[ \t]*\n\\(?:[ \t]*:" prop
                           ":.*\n\\)?[ \t]*:END:[ \t]*\\(?:\n\\|\\'\\)"))))
    (and (= body-end (ff/worktime--subtree-end (point)))
         (pcase kind
           ('day
            (and (string-match-p "\\`[0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\} [A-Za-z]\\{3\\}\\'" title)
                 (seq-every-p (lambda (tag) (equal tag "holiday")) tags)
                 (string-blank-p (replace-regexp-in-string
                                  (funcall drawer "HOLIDAY") "" body))))
           ('week
            (and (string-match-p "\\`KW [0-9]+ (.*)\\'" title)
                 (null tags)
                 (string-blank-p
                  (replace-regexp-in-string
                   "^[ \t]*#\\+BEGIN: clocktable[^\n]*:worktime week[^\0]*?\n[ \t]*#\\+END:[^\n]*\n?"
                   "" (replace-regexp-in-string (funcall drawer "WEEK_START") "" body)))))))))

(defun ff/worktime--prune (year)
  "Delete generated headings of YEAR before its OPENING_DATE.
These are holiday or empty days and then empty weeks ending before that
date, see `ff/worktime--generated-p'.  Return non-nil if any was deleted."
  (when-let* ((ypos (ff/worktime--find-year year)))
    (let ((start (ff/worktime--year-start year))
          deleted)
      (dolist (pass '(day week))
        (let (doomed)
          (save-excursion
            (goto-char (ff/worktime--after-heading (ff/worktime--find-year year)))
            (let ((end (ff/worktime--subtree-end (ff/worktime--find-year year)))
                  (re (if (eq pass 'day) "^\\*\\*\\* " "^\\*\\* ")))
              (while (re-search-forward re end t)
                (beginning-of-line)
                (let ((last (if (eq pass 'day)
                                (ff/worktime--day-key)
                              (when-let* ((ws (org-entry-get nil "WEEK_START")))
                                (ff/worktime--add-days ws 6)))))
                  (when (and last (string< last start) (ff/worktime--generated-p pass))
                    (push (cons (point-marker) (copy-marker (ff/worktime--subtree-end (point))))
                          doomed)))
                (forward-line 1))))
          ;; DOOMED is in reverse buffer order, so deleting keeps the rest valid.
          (pcase-dolist (`(,beg . ,end) doomed)
            (delete-region beg end)
            (set-marker beg nil)
            (set-marker end nil)
            (setq deleted t))))
      deleted)))

;; -------------------------------------------------------------------
;; Report refresh
;; -------------------------------------------------------------------
(defun ff/worktime--update-block-at (pos)
  "Update the clocktable in the entry of the heading at POS."
  (save-excursion
    (goto-char pos)
    (let ((limit (save-excursion (outline-next-heading) (point))))
      (forward-line 1)
      (when (re-search-forward "^[ \t]*#\\+BEGIN: clocktable" limit t)
        (beginning-of-line)
        (org-update-dblock)))))

(defun ff/worktime--refresh (date)
  "Update the week and year reports containing DATE."
  (ff/worktime--update-block-at (ff/worktime--goto-week date))
  (ff/worktime--update-block-at (ff/worktime--goto-year (ff/worktime--year date))))

(defun ff/worktime--update-all ()
  "Update all reports in the current buffer.
Unlike `org-update-all-dblocks', errors are not swallowed."
  (save-excursion
    (goto-char (point-min))
    (while (re-search-forward "^[ \t]*#\\+BEGIN: clocktable" nil t)
      (beginning-of-line)
      (org-update-dblock)
      (forward-line 1))))

;; -------------------------------------------------------------------
;; Report data
;; -------------------------------------------------------------------
(defun ff/worktime--scan (beg end)
  "Return a hash table DATE -> plist for the day headings between BEG and END."
  (let ((days (make-hash-table :test #'equal))
        (open-re (concat "^[ \t]*" org-clock-string "[ \t]*\\[[^]\n]*\\][ \t]*$")))
    (save-excursion
      (goto-char beg)
      (while (re-search-forward "^\\*\\*\\* " end t)
        (beginning-of-line)
        (when-let* ((date (ff/worktime--day-key)))
          (let* ((entry-end (save-excursion (outline-next-heading) (point)))
                 (running (and (org-clocking-p)
                               (eq (marker-buffer org-clock-hd-marker) (current-buffer))
                               (= (marker-position org-clock-hd-marker) (point))))
                 (open (save-excursion (re-search-forward open-re entry-end t))))
            (puthash date
                     (list :tags (org-get-tags nil t)
                           :break (org-entry-get nil "BREAK")
                           :holiday (org-entry-get nil "HOLIDAY")
                           :running running
                           :open (and open (not running))
                           :minutes (or (get-text-property (point) :org-clock-minutes) 0))
                     days)))
        (forward-line 1)))
    days))

(defun ff/worktime--day-info (date data target default-break today)
  "Compute the report values of DATE from its scan DATA.
TARGET is the daily target and DEFAULT-BREAK the break in minutes used
unless the day has a BREAK property, TODAY the current date."
  (let* ((tags (plist-get data :tags))
         (clocked (or (plist-get data :minutes) 0))
         (workday (ff/worktime--workday-p date))
         (brk (if (> clocked 0)
                  (min clocked (if-let* ((b (plist-get data :break)))
                                   (round (org-duration-to-minutes b))
                                 default-break))
                0))
         (holiday (and workday (member "holiday" tags) t))
         (vacation (and workday (not holiday) (member "vacation" tags) t))
         (vacfrac (if vacation (ff/worktime--vacation-share date) 0))
         (missing (and workday (string< date today) (zerop clocked)
                       (not holiday) (not vacation) (not (plist-get data :open))))
         (work (- clocked brk))
         (hol (if holiday target 0))
         (vac (if vacation target 0))
         (tgt (if (and workday (or holiday vacation (not (string> date today))))
                  target 0)))
    (list :date date
          :clocked clocked
          :break brk
          :work work
          :vacation vac
          :holiday hol
          :vacation-days vacfrac
          :target tgt
          :balance (- (+ work vac hol) tgt)
          :missing missing
          :status (string-join
                   (delq nil (list (and (plist-get data :running) "running")
                                   (and (plist-get data :open) "OPEN CLOCK")
                                   (and missing "MISSING")
                                   (and holiday (or (plist-get data :holiday) "holiday"))
                                   (and vacation (if (< vacfrac 1) "vacation (½)" "vacation"))
                                   (and (not workday) (> clocked 0) "weekend")
                                   (and (> clocked 0) (zerop brk) "no break")))
                   ", "))))

(defun ff/worktime--relevant-p (date data)
  "Return non-nil if DATE with scan DATA belongs into a report."
  (or (ff/worktime--workday-p date)
      (> (or (plist-get data :minutes) 0) 0)))

(defun ff/worktime--sum (infos key)
  "Sum KEY over the day INFOS."
  (apply #'+ (mapcar (lambda (i) (plist-get i key)) infos)))

(defun ff/worktime--count (infos key)
  "Count the day INFOS where KEY is non-zero and non-nil."
  (seq-count (lambda (i) (let ((v (plist-get i key)))
                           (and v (not (eql v 0)))))
             infos))

;; -------------------------------------------------------------------
;; Opening balance
;; -------------------------------------------------------------------
(defun ff/worktime--parse-balance (s year)
  "Return the signed H:MM balance S of YEAR in minutes."
  (if (and (stringp s)
           (string-match "\\`[ \t]*\\([+-]?\\)\\([0-9]+\\):\\([0-5][0-9]\\)[ \t]*\\'" s))
      (* (if (equal (match-string 1 s) "-") -1 1)
         (+ (* 60 (string-to-number (match-string 2 s)))
            (string-to-number (match-string 3 s))))
    (user-error "Invalid OPENING_BALANCE %S of %d, expected a signed H:MM like +10:46"
                s year)))

(defun ff/worktime--year-start (year)
  "Return the first date of YEAR covered by the reports.
This is the OPENING_DATE property of the year heading, or 1 January."
  (let ((d (when-let* ((ypos (ff/worktime--find-year year)))
             (org-entry-get ypos "OPENING_DATE"))))
    (if (null d)
        (format "%d-01-01" year)
      (setq d (string-trim d))
      (unless (and (string-match-p "\\`[0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\}\\'" d)
                   (equal (ff/worktime--add-days d 0) d)
                   (= (ff/worktime--year d) year))
        (user-error "Invalid OPENING_DATE %S of %d, expected a YYYY-MM-DD date in that year"
                    d year))
      d)))

(defun ff/worktime--previous-year (year)
  "Return the latest year before YEAR that has a heading, or nil."
  (save-excursion
    (goto-char (point-min))
    (let (best)
      (while (re-search-forward "^\\* \\([0-9]\\{4\\}\\)[ \t]*$" nil t)
        (let ((y (string-to-number (match-string 1))))
          (when (and (< y year) (or (null best) (> y best)))
            (setq best y))))
      best)))

(defun ff/worktime--year-days (year)
  "Return the scanned day headings of YEAR with their clocked minutes."
  (let ((ypos (ff/worktime--find-year year)))
    (save-excursion
      (save-restriction
        (widen)
        (narrow-to-region ypos (ff/worktime--subtree-end ypos))
        (org-clock-sum)
        (ff/worktime--scan (point-min) (point-max))))))

(defun ff/worktime--infos (days from to target default-break)
  "Return the infos of the relevant days from FROM to TO using scanned DAYS.
TARGET is the daily target, DEFAULT-BREAK the default break in minutes."
  (let ((today (ff/worktime--today))
        (date from)
        infos)
    (while (not (string> date to))
      (let ((data (gethash date days)))
        (when (ff/worktime--relevant-p date data)
          (push (ff/worktime--day-info date data target default-break today) infos)))
      (setq date (ff/worktime--add-days date 1)))
    (nreverse infos)))

(defun ff/worktime--closing (year)
  "Return the balance of YEAR at its end in minutes, including its opening."
  (+ (car (ff/worktime--opening year))
     (ff/worktime--sum (ff/worktime--infos (ff/worktime--year-days year)
                                           (ff/worktime--year-start year)
                                           (format "%d-12-31" year)
                                           (ff/worktime--target year)
                                           (ff/worktime--break year))
                       :balance)))

(defun ff/worktime--opening (year)
  "Return (MINUTES . LABEL), the opening balance of YEAR.
It is the OPENING_BALANCE property of the year heading, else the
closing balance of the previous year with a heading, else 0 with LABEL
nil."
  (let ((s (when-let* ((ypos (ff/worktime--find-year year)))
             (org-entry-get ypos "OPENING_BALANCE"))))
    (if s
        (cons (ff/worktime--parse-balance s year)
              (concat "Opening "
                      (ff/worktime--format (ff/worktime--time (ff/worktime--year-start year))
                                           "%d.%m.")))
      (if-let* ((prev (ff/worktime--previous-year year)))
          (cons (ff/worktime--closing prev) (format "Carried over from %d" prev))
        (cons 0 nil)))))

;; -------------------------------------------------------------------
;; Vacation balance
;; -------------------------------------------------------------------
(defun ff/worktime--parse-days (s prop year)
  "Return the number of days S of property PROP of YEAR."
  (if (and (stringp s)
           (string-match "\\`[ \t]*\\([0-9]+\\(?:\\.[05]\\)?\\)[ \t]*\\'" s))
      (string-to-number (match-string 1 s))
    (user-error "Invalid %s %S of %d, expected a number of days like 12 or 12.5"
                prop s year)))

(defun ff/worktime--entitlement (year)
  "Return the vacation days per year of YEAR (VACATION_ENTITLEMENT)."
  (if-let* ((v (ff/worktime--year-prop year "VACATION_ENTITLEMENT")))
      (ff/worktime--parse-days v "VACATION_ENTITLEMENT" year)
    (user-error "No VACATION_ENTITLEMENT for %d or an earlier year" year)))

(defun ff/worktime--opening-vacation-set-p (year)
  "Return the OPENING_VACATION property of YEAR, or nil."
  (when-let* ((ypos (ff/worktime--find-year year)))
    (org-entry-get ypos "OPENING_VACATION")))

(defun ff/worktime--vacation-opening (year)
  "Return the vacation days available in YEAR as a list of (LABEL . DAYS).
This is OPENING_VACATION, else the days left at the end of the previous
year with a heading plus the entitlement of YEAR."
  (if-let* ((s (ff/worktime--opening-vacation-set-p year)))
      (list (cons (concat "Opening "
                          (ff/worktime--format
                           (ff/worktime--time (ff/worktime--year-start year)) "%d.%m."))
                  (ff/worktime--parse-days s "OPENING_VACATION" year)))
    (let ((ent (cons (format "Entitlement %d" year) (ff/worktime--entitlement year))))
      (if-let* ((prev (ff/worktime--previous-year year)))
          (list (cons (format "Carried over from %d" prev) (ff/worktime--vacation-left prev))
                ent)
        (list ent)))))

(defun ff/worktime--vacation-used (year)
  "Return (TAKEN . BOOKED), the vacation days of YEAR until and after today."
  (let ((today (ff/worktime--today))
        (days (if-let* ((ypos (ff/worktime--find-year year)))
                  (ff/worktime--scan ypos (ff/worktime--subtree-end ypos))
                (make-hash-table :test #'equal)))
        (taken 0)
        (booked 0))
    (dolist (i (ff/worktime--infos days (ff/worktime--year-start year)
                                   (format "%d-12-31" year) 0 0))
      (let ((d (plist-get i :vacation-days)))
        (if (string> (plist-get i :date) today)
            (setq booked (+ booked d))
          (setq taken (+ taken d)))))
    (cons taken booked)))

(defun ff/worktime--vacation-left (year)
  "Return the vacation days of YEAR left after all booked vacation."
  (let ((used (ff/worktime--vacation-used year)))
    (- (apply #'+ (mapcar #'cdr (ff/worktime--vacation-opening year)))
       (car used) (cdr used))))

(defun ff/worktime--check-vacation-left (dates what)
  "Reject the booking WHAT of vacation on DATES if too few days are left.
Booking in a year also reduces the days carried over into later years."
  (when dates
    (let ((need (make-hash-table))
          (first (ff/worktime--year (car dates)))
          (carry 0)
          years reasons)
      (dolist (d dates)
        (let ((y (ff/worktime--year d)))
          (setq first (min first y))
          (puthash y (+ (gethash y need 0) (ff/worktime--vacation-share d)) need)))
      (save-excursion
        (goto-char (point-min))
        (while (re-search-forward "^\\* \\([0-9]\\{4\\}\\)[ \t]*$" nil t)
          (push (string-to-number (match-string 1)) years)))
      (maphash (lambda (y _) (push y years)) need)
      (dolist (y (sort (delete-dups (seq-filter (lambda (y) (>= y first)) years)) #'<))
        (when (ff/worktime--opening-vacation-set-p y) (setq carry 0))
        (setq carry (+ carry (gethash y need 0)))
        (when (> carry 0)
          (let ((left (- (ff/worktime--vacation-left y) carry)))
            (when (< left 0)
              (push (format "%d would have %g vacation day(s) left" y left) reasons)))))
      (when reasons (ff/worktime--reject what (nreverse reasons))))))

(defun ff/worktime--insert-table (rows)
  "Insert ROWS (lists of strings or `hline') as an aligned Org table."
  (let ((start (point)))
    (dolist (r rows)
      (insert (if (eq r 'hline)
                  "|-"
                (concat "| " (mapconcat #'identity r " | ") " |"))
              "\n"))
    (save-excursion (goto-char start) (org-table-align))))

(defun ff/worktime--balance-table (infos overall)
  "Insert the total/target/balance table for INFOS.
OVERALL is the balance in minutes including the opening balance."
  (let ((total (+ (ff/worktime--sum infos :work)
                  (ff/worktime--sum infos :vacation)
                  (ff/worktime--sum infos :holiday)))
        (target (ff/worktime--sum infos :target)))
    (ff/worktime--insert-table
     `(("Total" "Target" "Balance" "Overall" "Missing")
       hline
       (,(ff/worktime--hm total) ,(ff/worktime--hm target)
        ,(ff/worktime--hm (- total target) t)
        ,(ff/worktime--hm overall t)
        ,(number-to-string (ff/worktime--count infos :missing)))))))

(defun ff/worktime--week-report (hpos days)
  "Insert the report of the week heading at HPOS using scanned DAYS."
  (let* ((start (or (org-entry-get hpos "WEEK_START")
                    (user-error "Week heading without WEEK_START property")))
         (end (ff/worktime--add-days start 6))
         (year (save-excursion
                 (goto-char hpos)
                 (org-up-heading-safe)
                 (string-to-number (org-get-heading t t t t))))
         (ystart (ff/worktime--year-start year))
         (target (ff/worktime--target year))
         (brk (ff/worktime--break year))
         (today (ff/worktime--today))
         infos)
    (if (string< end ystart)
        (insert (format "Before the opening balance of %s.\n"
                        (ff/worktime--format (ff/worktime--time ystart) "%d.%m.%Y")))
      (dotimes (i 7)
        (let* ((date (ff/worktime--add-days start i))
               (data (gethash date days)))
          (when (and (= (ff/worktime--year date) year)
                     (not (string< date ystart))
                     (ff/worktime--relevant-p date data))
            (push (ff/worktime--day-info date data target brk today) infos))))
      (setq infos (nreverse infos))
      (ff/worktime--insert-table
       (append
        '(("Day" "Clocked" "Break" "Work" "Vacation" "Holidays" "Balance" "Status") hline)
        (mapcar (lambda (i)
                  (let ((date (plist-get i :date)))
                    (list (concat date " " (ff/worktime--format (ff/worktime--time date) "%a"))
                          (ff/worktime--hm (plist-get i :clocked))
                          (if (> (plist-get i :clocked) 0)
                              (format "%d:%02d" (/ (plist-get i :break) 60)
                                      (% (plist-get i :break) 60))
                            "")
                          (ff/worktime--hm (plist-get i :work))
                          (ff/worktime--hm (plist-get i :vacation))
                          (ff/worktime--hm (plist-get i :holiday))
                          (if (and (zerop (plist-get i :target))
                                   (zerop (plist-get i :balance)))
                              ""
                            (ff/worktime--hm (plist-get i :balance) t))
                          (plist-get i :status))))
                infos)
        `(hline
          ("Total"
           ,(ff/worktime--hm (ff/worktime--sum infos :clocked))
           ,(ff/worktime--hm (ff/worktime--sum infos :break))
           ,(ff/worktime--hm (ff/worktime--sum infos :work))
           ,(ff/worktime--hm (ff/worktime--sum infos :vacation))
           ,(ff/worktime--hm (ff/worktime--sum infos :holiday))
           ,(ff/worktime--hm (ff/worktime--sum infos :balance) t)
           ""))))
      (insert "\n")
      (ff/worktime--balance-table
       infos
       (+ (car (ff/worktime--opening year))
          (ff/worktime--sum (ff/worktime--infos (ff/worktime--year-days year) ystart
                                                (if (= (ff/worktime--year end) year)
                                                    end
                                                  (format "%d-12-31" year))
                                                target brk)
                            :balance))))))

(defun ff/worktime--year-report (hpos days)
  "Insert the report of the year heading at HPOS using scanned DAYS."
  (let* ((year (string-to-number (save-excursion
                                   (goto-char hpos)
                                   (org-get-heading t t t t))))
         (target (ff/worktime--target year))
         (brk (ff/worktime--break year))
         (today (ff/worktime--today))
         (date (ff/worktime--year-start year))
         (opening (ff/worktime--opening year))
         (running (car opening))
         (months (make-vector 13 nil))
         rows all)
    (while (= (ff/worktime--year date) year)
      (let ((data (gethash date days)))
        (when (ff/worktime--relevant-p date data)
          (let ((info (ff/worktime--day-info date data target brk today))
                (m (string-to-number (substring date 5 7))))
            (when (or (not (string> date today)) data)
              (aset months m (cons info (aref months m))))
            (push info all))))
      (setq date (ff/worktime--add-days date 1)))
    (when (cdr opening)
      (push (list (cdr opening) "" "" "" "" ""
                  (ff/worktime--hm running t) (ff/worktime--hm running t) "")
            rows))
    (dotimes (i 12)
      (when-let* ((infos (aref months (1+ i))))
        (let* ((work (ff/worktime--sum infos :work))
               (vac (ff/worktime--sum infos :vacation))
               (hol (ff/worktime--sum infos :holiday))
               (tgt (ff/worktime--sum infos :target))
               (bal (- (+ work vac hol) tgt)))
          (setq running (+ running bal))
          (push (list (ff/worktime--format
                       (ff/worktime--time (format "%d-%02d-01" year (1+ i))) "%B")
                      (ff/worktime--hm work) (ff/worktime--hm vac) (ff/worktime--hm hol)
                      (ff/worktime--hm (+ work vac hol)) (ff/worktime--hm tgt)
                      (ff/worktime--hm bal t) (ff/worktime--hm running t)
                      (number-to-string (ff/worktime--count infos :missing)))
                rows))))
    (let* ((work (ff/worktime--sum all :work))
           (vac (ff/worktime--sum all :vacation))
           (hol (ff/worktime--sum all :holiday))
           (tgt (ff/worktime--sum all :target)))
      (ff/worktime--insert-table
       (append
        '(("Month" "Work" "Vacation" "Holidays" "Total" "Target" "Balance" "Running" "Missing")
          hline)
        (nreverse rows)
        `(hline
          ("Total" ,(ff/worktime--hm work) ,(ff/worktime--hm vac) ,(ff/worktime--hm hol)
           ,(ff/worktime--hm (+ work vac hol)) ,(ff/worktime--hm tgt)
           ,(ff/worktime--hm (+ (car opening) (- (+ work vac hol) tgt)) t)
           ""
           ,(number-to-string (ff/worktime--count all :missing))))))
      (insert "\n")
      (ff/worktime--insert-table
       `(("Category" "Days" "Hours")
         hline
         ("Work" ,(number-to-string (ff/worktime--count all :work)) ,(ff/worktime--hm work))
         ("Vacation" ,(format "%g" (ff/worktime--sum all :vacation-days)) ,(ff/worktime--hm vac))
         ("Public holidays" ,(number-to-string (ff/worktime--count all :holiday)) ,(ff/worktime--hm hol))
         hline
         ("Total" "" ,(ff/worktime--hm (+ work vac hol)))))
      (let* ((vopen (ff/worktime--vacation-opening year))
             (used (ff/worktime--vacation-used year))
             (left (- (apply #'+ (mapcar #'cdr vopen)) (car used) (cdr used))))
        (insert "\n")
        (ff/worktime--insert-table
         (append '(("Vacation" "Days") hline)
                 (mapcar (lambda (o) (list (car o) (format "%g" (cdr o)))) vopen)
                 `(("Taken" ,(format "%g" (car used)))
                   ("Booked" ,(format "%g" (cdr used)))
                   hline
                   ("Left" ,(format "%g" left)))))))))

(defun ff/worktime-clocktable-formatter (ipos tables params)
  "Clocktable formatter writing worktime reports at IPOS.
TABLES is the clocktable data; the :worktime entry of PARAMS selects the
report (`year' or `week')."
  (let ((minutes (make-hash-table :test #'equal)))
    (dolist (tbl tables)
      (dolist (e (nth 2 tbl))
        (let ((hl (nth 1 e)))
          (when (and (= (nth 0 e) 3)
                     (string-match "[0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\}" hl))
            (let ((d (match-string 0 hl)))
              (puthash d (+ (nth 4 e) (gethash d minutes 0)) minutes))))))
    (goto-char ipos)
    (let* ((hpos (save-excursion (org-back-to-heading t) (point)))
           (days (save-restriction
                   (widen)
                   (ff/worktime--scan hpos (ff/worktime--subtree-end hpos)))))
      (maphash (lambda (d p) (puthash d (plist-put p :minutes (gethash d minutes 0)) days))
               days)
      (save-restriction
        (widen)
        (pcase (plist-get params :worktime)
          ('week (ff/worktime--week-report hpos days))
          ('year (ff/worktime--year-report hpos days))
          (kind (user-error "Unknown :worktime report %S" kind)))))))

;; -------------------------------------------------------------------
;; Booking checks
;; -------------------------------------------------------------------
(defun ff/worktime--heading-day ()
  "Return the date of the day heading containing point, or nil."
  (save-excursion
    (condition-case nil
        (progn (org-back-to-heading t) (ff/worktime--day-key))
      (error nil))))

(defun ff/worktime--clock-ranges (&optional no-running)
  "Return the clock ranges of the current buffer, sorted by start.
Each is a plist with :start, :end (nil for the running clock) and :day,
the date of the day heading holding it.  Open clocks that are not
running are ignored; with NO-RUNNING the running clock is ignored too."
  (let ((re (concat "^[ \t]*" org-clock-string
                    "[ \t]*\\(\\[[^]\n]+\\]\\)--\\(\\[[^]\n]+\\]\\)"))
        ranges)
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward re nil t)
        (let ((s (match-string 1))
              (e (match-string 2)))
          (push (list :start (org-time-string-to-time s)
                      :end (org-time-string-to-time e)
                      :day (ff/worktime--heading-day))
                ranges))))
    (when (and (not no-running)
               (org-clocking-p)
               (eq (marker-buffer org-clock-marker) (current-buffer)))
      (push (list :start org-clock-start-time
                  :end nil
                  :day (save-excursion
                         (goto-char org-clock-hd-marker)
                         (ff/worktime--day-key)))
            ranges))
    (sort ranges (lambda (a b) (time-less-p (plist-get a :start)
                                            (plist-get b :start))))))

(defun ff/worktime--overlaps (start end &optional no-running)
  "Return the clock ranges overlapping START to END.
END nil means open ended.  Ranges that only touch do not overlap.
NO-RUNNING is passed to `ff/worktime--clock-ranges'."
  (seq-filter (lambda (r)
                (let ((s (plist-get r :start))
                      (e (plist-get r :end)))
                  (and (or (null e) (time-less-p start e))
                       (or (null end) (time-less-p s end)))))
              (ff/worktime--clock-ranges no-running)))

(defun ff/worktime--describe-time (time date)
  "Format TIME as HH:MM, prefixed by its date unless that is DATE."
  (ff/worktime--format time (if (equal (ff/worktime--format time) date)
                                "%H:%M"
                              "%Y-%m-%d %H:%M")))

(defun ff/worktime--describe-range (range date)
  "Describe the clock RANGE; times on DATE are shown without date."
  (let ((s (plist-get range :start))
        (e (plist-get range :end)))
    (if e
        (format "%s–%s" (ff/worktime--describe-time s date)
                (ff/worktime--describe-time e date))
      (format "running clock since %s" (ff/worktime--describe-time s date)))))

(defun ff/worktime--clocked-days ()
  "Return a hash table DATE -> clock ranges booked on that day."
  (let ((days (make-hash-table :test #'equal)))
    (dolist (r (ff/worktime--clock-ranges))
      (when-let* ((d (plist-get r :day)))
        (push r (gethash d days))))
    days))

(defun ff/worktime--clocked-summary (ranges)
  "Describe the clocked time of RANGES, e.g. \"3:15, running clock\"."
  (let ((minutes (apply #'+ (mapcar (lambda (r)
                                      (if-let* ((e (plist-get r :end)))
                                          (round (float-time
                                                  (time-subtract e (plist-get r :start)))
                                                 60)
                                        0))
                                    ranges)))
        (running (seq-some (lambda (r) (null (plist-get r :end))) ranges)))
    (string-join (delq nil (list (and (or (> minutes 0) (not running))
                                      (format "%d:%02d" (/ minutes 60) (% minutes 60)))
                                 (and running "running clock")))
                 ", ")))

(defun ff/worktime--reject (what reasons)
  "Reject the booking WHAT with a `user-error' listing REASONS."
  (user-error "Rejected %s: %s; nothing was booked" what (string-join reasons "; ")))

(defun ff/worktime--check-clock (what date start end &optional no-running)
  "Reject the clock booking WHAT on DATE from START to END if it conflicts.
END nil means open ended.  The booking conflicts if it overlaps a clock
range or DATE is a vacation day.  NO-RUNNING ignores the running clock."
  (let ((reasons
         (delq nil
               (list (and (member "vacation" (ff/worktime--day-tags date))
                          (format "%s is a vacation day" date))
                     (when-let* ((o (ff/worktime--overlaps start end no-running)))
                       (concat "overlaps "
                               (mapconcat (lambda (r) (ff/worktime--describe-range r date))
                                          o ", ")))))))
    (when reasons (ff/worktime--reject what reasons))))

(defun ff/worktime--open-clock-start (date)
  "Return the start of an open clock on the day heading of DATE, or nil."
  (when-let* ((pos (ff/worktime--find-day date)))
    (save-excursion
      (goto-char pos)
      (let ((end (save-excursion (outline-next-heading) (point))))
        (when (re-search-forward (concat "^[ \t]*" org-clock-string
                                         "[ \t]*\\(\\[[^]\n]*\\]\\)[ \t]*$")
                                 end t)
          (org-time-string-to-time (match-string-no-properties 1)))))))

;; -------------------------------------------------------------------
;; Commands
;; -------------------------------------------------------------------
(defun ff/worktime-open ()
  "Open the worktime file."
  (interactive)
  (pop-to-buffer (ff/worktime--ensure-file)))

(defun ff/worktime-clock-in ()
  "Clock in on today's heading, creating year, week and day as needed.
Rejected on a vacation day and if it would overlap a booked clock range."
  (interactive)
  (let ((date (ff/worktime--today)))
    (with-current-buffer (ff/worktime--ensure-file)
      (let ((inhibit-read-only t))
        (save-restriction
          (widen)
          (ff/worktime--target (ff/worktime--year date))
          ;; With `org-clock-in-resume', an open clock is resumed from its start.
          (let* ((open (ff/worktime--open-clock-start date))
                 (start (or open (current-time))))
            (ff/worktime--check-clock
             (if open
                 (format "clock-in resuming the open clock of %s"
                         (ff/worktime--describe-time open date))
               (format "clock-in at %s" (ff/worktime--describe-time start date)))
             date start nil t))
          (ff/worktime--goto-day date)
          (when (and (member "holiday" (org-get-tags nil t))
                     (not (y-or-n-p (format "%s is a holiday.  Clock in anyway? " date))))
            (user-error "Aborted"))
          (org-clock-in)
          (save-buffer))))))

(defun ff/worktime-clock-out (&optional no-break)
  "Clock out and refresh the reports.
With prefix argument NO-BREAK, do not subtract a break for that day."
  (interactive "P")
  (unless (org-clocking-p) (user-error "No running clock"))
  (let ((buf (marker-buffer org-clock-hd-marker))
        (hd (copy-marker org-clock-hd-marker))
        (inhibit-read-only t))
    (with-current-buffer buf
      (ff/worktime--keeping-point
       (lambda ()
         (org-clock-out)
         (save-excursion
           (save-restriction
             (widen)
             (goto-char hd)
             (when no-break (org-entry-put nil "BREAK" "0:00"))
             (when-let* ((date (ff/worktime--day-key))
                         ((file-equal-p (buffer-file-name) (ff/worktime--file))))
               (ff/worktime--refresh date))))))
      (save-buffer))
    (set-marker hd nil)))

(defun ff/worktime-set-break (date duration)
  "Set the break of DATE to DURATION (H:MM)."
  (interactive (list (org-read-date nil nil nil "Day: ")
                     (ff/worktime--read-duration "Break (H:MM): " "0:00")))
  (ff/worktime--with-file
    (ff/worktime--goto-day date)
    (org-entry-put nil "BREAK" duration)
    (ff/worktime--refresh date)
    (save-buffer)))

(defun ff/worktime--date-time (date hm)
  "Return the time value of DATE (\"YYYY-MM-DD\") at HM (\"HH:MM\")."
  (ff/worktime--time date (string-to-number (substring hm 0 2))
                     (string-to-number (substring hm 3 5))))

(defun ff/worktime-add-entry (date start end &optional no-break)
  "Add a clock entry on DATE from START to END (HH:MM).
With prefix argument NO-BREAK, do not subtract a break for that day.
Rejected on a vacation day and if it overlaps a booked clock range,
including the running clock.  Interactively, a vacation day is rejected
before the times are read and a START inside a booked range before END
is read."
  (interactive
   (let ((date (org-read-date nil nil nil "Day: ")))
     (ff/worktime--with-file
       (when (member "vacation" (ff/worktime--day-tags date))
         (ff/worktime--reject (format "entry on %s" date)
                              (list (format "%s is a vacation day" date)))))
     (let ((start (ff/worktime--read-time "Start (HH:MM): ")))
       (ff/worktime--with-file
         (let ((from (ff/worktime--date-time date start)))
           ;; The first minute of the entry overlaps iff START lies in a range.
           (ff/worktime--check-clock (format "entry on %s starting %s" date start)
                                     date from (time-add from 60))))
       (list date start
             (ff/worktime--read-time "End (HH:MM): ")
             current-prefix-arg))))
  (unless (string< start end) (user-error "End must be after start"))
  (let ((from (ff/worktime--date-time date start))
        (to (ff/worktime--date-time date end)))
    (ff/worktime--with-file
      (ff/worktime--check-clock (format "%s %s–%s" date start end) date from to)
      (ff/worktime--goto-day date)
      (when no-break (org-entry-put nil "BREAK" "0:00"))
      (org-clock-find-position nil)
      (insert-before-markers-and-inherit "\n")
      (backward-char 1)
      (indent-according-to-mode)
      (insert org-clock-string " "
              (ff/worktime--format from "[%Y-%m-%d %a %H:%M]") "--"
              (ff/worktime--format to "[%Y-%m-%d %a %H:%M]"))
      (org-clock-update-time-maybe)
      (ff/worktime--refresh date)
      (save-buffer))))

(defun ff/worktime--vacation-days (from to what)
  "Return the dates from FROM to TO to be booked as vacation.
These are the weekdays that are neither public holidays nor tagged as
holiday or vacation, plus the other `ff/worktime-half-vacation-days'
of a year if one of them is in the range.  Reject the booking WHAT if
one of them already has clocked time."
  (let ((date from) dates cache book conflicts
        (clocked (ff/worktime--clocked-days)))
    (while (not (string> date to))
      (push date dates)
      (let ((halves (ff/worktime--half-vacation-dates (ff/worktime--year date))))
        (when (member date halves)
          (setq dates (append halves dates))))
      (setq date (ff/worktime--add-days date 1)))
    (dolist (date (sort (delete-dups dates) #'string<))
      (let* ((year (ff/worktime--year date))
             (hols (or (alist-get year cache)
                       (setf (alist-get year cache) (ff/worktime--holidays year)))))
        (when (and (ff/worktime--workday-p date) (not (assoc date hols)))
          (let ((tags (ff/worktime--day-tags date)))
            (unless (or (member "holiday" tags) (member "vacation" tags))
              (push date book)
              (when-let* ((ranges (gethash date clocked)))
                (push (format "%s (%s%s)" date
                              (ff/worktime--clocked-summary ranges)
                              (if (or (string< date from) (string> date to))
                                  ", booked along as half vacation day"
                                ""))
                      conflicts)))))))
    (when conflicts
      (ff/worktime--reject what (list (concat "clocked time on "
                                              (string-join (nreverse conflicts) ", ")))))
    (ff/worktime--check-vacation-left book what)
    (nreverse book)))

(defun ff/worktime-add-vacation (from to)
  "Mark all weekdays from FROM to TO that are not holidays as vacation.
If the range contains one of `ff/worktime-half-vacation-days', the
others of that year are booked as well.  The whole range is rejected
if a day to be booked already has clocked time.  Interactively, FROM
is checked as soon as it is selected."
  (interactive
   (let ((from (org-read-date nil nil nil "Vacation from: ")))
     (ff/worktime--with-file
       (ff/worktime--vacation-days from from (format "vacation from %s" from)))
     (let ((to (org-read-date nil nil nil "Vacation to: "
                              (org-time-string-to-time from))))
       (when (string> from to) (user-error "End date before start date"))
       (list from to))))
  (when (string> from to) (user-error "End date before start date"))
  (let ((n 0))
    (ff/worktime--with-file
      (dolist (date (ff/worktime--vacation-days from to (format "vacation %s–%s" from to)))
        (ff/worktime--goto-day date)
        (org-toggle-tag "vacation" 'on)
        (setq n (+ n (ff/worktime--vacation-share date))))
      (ff/worktime--update-all)
      (save-buffer))
    (message "%g vacation day(s) added" n)))

(defun ff/worktime--check-holiday (date)
  "Reject booking DATE as holiday if it is none yet and has clocked time."
  (unless (member "holiday" (ff/worktime--day-tags date))
    (when-let* ((ranges (gethash date (ff/worktime--clocked-days))))
      (ff/worktime--reject (format "holiday %s" date)
                           (list (format "clocked time on %s (%s)" date
                                         (ff/worktime--clocked-summary ranges)))))))

(defun ff/worktime-add-holiday (date name)
  "Mark DATE as public holiday called NAME.
Rejected if DATE is not a holiday yet and already has clocked time.
Interactively, DATE is checked before the name is read."
  (interactive
   (let ((date (org-read-date nil nil nil "Holiday: ")))
     (ff/worktime--with-file (ff/worktime--check-holiday date))
     (list date (read-string "Name: "))))
  (ff/worktime--with-file
    (ff/worktime--check-holiday date)
    (ff/worktime--mark-day date "holiday" (unless (string-empty-p name) name))
    (ff/worktime--refresh date)
    (save-buffer)))

(defun ff/worktime-import-holidays (year)
  "Create the public holidays of YEAR."
  (interactive (list (read-number "Year: " (ff/worktime--year (ff/worktime--today)))))
  (ff/worktime--with-file
    (ff/worktime--goto-year year)
    (ff/worktime--import-holidays-1 year)
    (ff/worktime--update-all)
    (save-buffer)))

(defun ff/worktime-set-opening (year date balance &optional vacation)
  "Set the opening DATE, BALANCE and VACATION days left of YEAR.
Days of YEAR before DATE are left out of the reports, and generated
headings before it are deleted.  BALANCE is a signed H:MM such as
\"+10:46\"; if it is empty, the closing balance of the previous year is
carried over.  VACATION is a number of days such as \"12.5\"; if it is
nil or empty, the days left in the previous year plus the entitlement
are available."
  (interactive
   (let* ((year (read-number "Year: " (ff/worktime--year (ff/worktime--today))))
          (date (org-read-date nil nil nil "Opening date: "
                               (ff/worktime--time (format "%d-01-01" year)))))
     (unless (= (ff/worktime--year date) year)
       (user-error "%s is not in %d" date year))
     (let ((balance (read-string "Opening balance (signed H:MM, empty to carry over): ")))
       (unless (string-empty-p (string-trim balance))
         (ff/worktime--parse-balance balance year))
       (let ((vacation (read-string "Vacation days left (empty to carry over): ")))
         (unless (string-empty-p (string-trim vacation))
           (ff/worktime--parse-days vacation "OPENING_VACATION" year))
         (list year date balance vacation)))))
  (unless (= (ff/worktime--year date) year)
    (user-error "%s is not in %d" date year))
  (let ((minutes (unless (string-empty-p (string-trim balance))
                   (ff/worktime--parse-balance balance year)))
        (days (when (and vacation (not (string-empty-p (string-trim vacation))))
                (ff/worktime--parse-days vacation "OPENING_VACATION" year))))
    (ff/worktime--with-file
      (let* ((new (not (ff/worktime--find-year year)))
             (ypos (ff/worktime--goto-year year t)))
        (if (equal date (format "%d-01-01" year))
            (org-entry-delete ypos "OPENING_DATE")
          (org-entry-put ypos "OPENING_DATE" date))
        (if minutes
            (org-entry-put ypos "OPENING_BALANCE" (ff/worktime--hm minutes t))
          (org-entry-delete ypos "OPENING_BALANCE"))
        (if days
            (org-entry-put ypos "OPENING_VACATION" (format "%g" days))
          (org-entry-delete ypos "OPENING_VACATION"))
        (when new (ff/worktime--import-holidays-1 year)))
      (ff/worktime--prune year)
      (ff/worktime--ensure-weeks year t)
      (ff/worktime--update-all)
      (save-buffer))))

(defun ff/worktime-update-reports ()
  "Update all reports in the worktime file.
Generated headings before the OPENING_DATE of a year are deleted, the
missing weeks of all years up to today are created and the weeks are
sorted with the newest on top."
  (interactive)
  (ff/worktime--with-file
    (let ((this-year (ff/worktime--year (ff/worktime--today)))
          years)
      (save-excursion
        (goto-char (point-min))
        (while (re-search-forward "^\\* \\([0-9]\\{4\\}\\)[ \t]*$" nil t)
          (push (string-to-number (match-string 1)) years)))
      (dolist (y years)
        (ff/worktime--prune y)
        (when (<= y this-year)
          (ff/worktime--ensure-weeks y t))
        (ff/worktime--sort-weeks y)))
    (ff/worktime--update-all)
    (save-buffer)))

(defun ff/worktime-update-section ()
  "Update the reports of the section at point.
On a day or week heading, update that week and its year; on a year
heading, update the year.  Outside the worktime file, update the
current week and year."
  (interactive)
  (if (not (and buffer-file-name
                (file-equal-p buffer-file-name (ff/worktime--file))))
      (ff/worktime--with-file
        (ff/worktime--refresh (ff/worktime--today))
        (save-buffer))
    (let ((inhibit-read-only t))
      (ff/worktime--keeping-point
       (lambda ()
         (save-excursion
           (save-restriction
             (widen)
             (condition-case nil
                 (org-back-to-heading t)
               (error (user-error "Not in a worktime section")))
             (while (and (> (org-current-level) 2) (org-up-heading-safe)))
             (when (= (org-current-level) 2)
               (ff/worktime--update-block-at (point))
               (org-up-heading-safe))
             (ff/worktime--update-block-at (point))))))
      (save-buffer))))

(defun ff/worktime-list-missing (year)
  "Select a missing day or open clock of YEAR and fix it.
Uses the current year unless called with a prefix argument."
  (interactive (list (if current-prefix-arg
                         (read-number "Year: ")
                       (ff/worktime--year (ff/worktime--today)))))
  (let ((today (ff/worktime--today))
        items)
    (ff/worktime--with-file
      (let ((ypos (or (ff/worktime--find-year year)
                      (user-error "No entries for %d" year))))
        (org-clock-sum)
        (let ((days (ff/worktime--scan ypos (ff/worktime--subtree-end ypos)))
              (target (ff/worktime--target year))
              (brk (ff/worktime--break year))
              (date (ff/worktime--year-start year)))
          (while (and (= (ff/worktime--year date) year) (string< date today))
            (let* ((data (gethash date days))
                   (info (ff/worktime--day-info date data target brk today))
                   (label (concat date " "
                                  (ff/worktime--format (ff/worktime--time date) "%a"))))
              (cond ((plist-get data :open)
                     (push (cons (concat label "  OPEN CLOCK") (cons date 'open)) items))
                    ((plist-get info :missing)
                     (push (cons (concat label "  MISSING") (cons date 'missing)) items))))
            (setq date (ff/worktime--add-days date 1))))))
    (unless items (user-error "Nothing missing in %d" year))
    (let* ((choice (cdr (assoc (completing-read "Fix: " (reverse items) nil t) items)))
           (date (car choice)))
      (if (eq (cdr choice) 'missing)
          (ff/worktime-add-entry date
                                 (ff/worktime--read-time (format "%s start (HH:MM): " date))
                                 (ff/worktime--read-time (format "%s end (HH:MM): " date)))
        (ff/worktime-open)
        (widen)
        (ff/worktime--goto-day date)
        (org-fold-show-entry)))))

;; -------------------------------------------------------------------
;; Setup
;; -------------------------------------------------------------------
(setq org-clock-persist t
      org-clock-in-resume t)
(org-clock-persistence-insinuate)

(defvar-keymap ff/worktime-map
  :doc "Keymap for worktime commands."
  "i" #'ff/worktime-clock-in
  "o" #'ff/worktime-clock-out
  "a" #'ff/worktime-add-entry
  "b" #'ff/worktime-set-break
  "v" #'ff/worktime-add-vacation
  "h" #'ff/worktime-add-holiday
  "H" #'ff/worktime-import-holidays
  "O" #'ff/worktime-set-opening
  "m" #'ff/worktime-list-missing
  "r" #'ff/worktime-update-reports
  "u" #'ff/worktime-update-section
  "f" #'ff/worktime-open)

(keymap-global-set "C-c w" ff/worktime-map)

(provide 'ff-worktime)

;;; ff-worktime.el ends here
