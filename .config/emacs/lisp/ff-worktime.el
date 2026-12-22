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
;; Every day with clocked time gets a break of `ff/worktime-break'
;; subtracted, unless its BREAK property says otherwise.  Days tagged
;; :holiday: or :vacation: are credited with the daily target of the
;; year (`ff/worktime-daily-target').  Vacation on a holiday or a
;; weekend is not counted.  Vacation on `ff/worktime-half-vacation-days'
;; (24 and 31 December) counts as half a vacation day each, and booking
;; one of them books the others of that year too.  The reports are
;; dynamic `org-clocktable' blocks using `ff/worktime-clocktable-formatter'.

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

(defcustom ff/worktime-daily-target '((2026 . 7)
                                      (2027 . 7))
  "Alist mapping a year to the daily target working time.
The value is either a number of hours or an \"H:MM\" string.  Holidays
and vacation days are credited with this amount."
  :type '(alist :key-type integer :value-type (choice number string)))

(defcustom ff/worktime-break "0:45"
  "Break subtracted from every day with clocked time.
Override it per day with the BREAK property."
  :type 'string)

(defcustom ff/worktime-holidays
  '((holiday-fixed 1 1 "Neujahr")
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
    (holiday-fixed 12 26 "2. Weihnachtstag"))
  "Public holidays (Baden-Württemberg) in `calendar-holidays' format."
  :type 'sexp)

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

(defun ff/worktime--target (year)
  "Return the daily target of YEAR in minutes."
  (let ((v (alist-get year ff/worktime-daily-target)))
    (cond ((numberp v) (round (* 60 v)))
          ((stringp v) (round (org-duration-to-minutes v)))
          (t (user-error "No daily target for %d in `ff/worktime-daily-target'"
                         year)))))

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

(defun ff/worktime--holidays (year)
  "Return an alist (DATE . NAME) of the public holidays in YEAR."
  (let ((calendar-holidays ff/worktime-holidays)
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
        (insert "#+TITLE: Worktime\n\n"))
      (message "Created worktime file %s" file))
    (let ((buf (find-file-noselect file)))
      (with-current-buffer buf
        (unless (derived-mode-p 'org-mode) (org-mode))
        (save-excursion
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
              (when changed (save-buffer))))))
      buf)))

(defmacro ff/worktime--with-file (&rest body)
  "Run BODY in the widened buffer visiting the worktime file.
The buffer is modified even if it is read-only (e.g. in `view-mode')."
  (declare (indent 0))
  `(with-current-buffer (ff/worktime--ensure-file)
     (let ((inhibit-read-only t))
       (save-restriction
         (widen)
         ,@body))))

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

(defun ff/worktime--goto-year (year)
  "Go to the heading of YEAR, creating it (and its holidays) if needed."
  (let* ((key (number-to-string year))
         (res (ff/worktime--find-child
               (point-min) (point-max) 1 key #'ff/worktime--year-key
               (concat "* " key "\n" (ff/worktime--block 'year 'tree))
               t)))
    (if (not (cdr res))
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

(defun ff/worktime--find-week (year start)
  "Return non-nil if YEAR has a week heading starting on START."
  (when-let* ((ypos (ff/worktime--find-year year)))
    (save-excursion
      (goto-char ypos)
      (re-search-forward (format "^[ \t]*:WEEK_START:[ \t]+%s[ \t]*$" (regexp-quote start))
                         (ff/worktime--subtree-end ypos) t))))

(defun ff/worktime--ensure-weeks (year &optional no-update)
  "Create the missing week headings of YEAR up to the current week.
Unless NO-UPDATE, update the reports of the new weeks and of YEAR (if
YEAR has a daily target).  Return non-nil if a week was created."
  (let ((date (format "%d-01-01" year))
        (today (ff/worktime--today))
        created)
    (save-excursion
      (while (and (= (ff/worktime--year date) year) (not (string> date today)))
        (unless (ff/worktime--find-week year (ff/worktime--week-start date))
          (push (copy-marker (ff/worktime--goto-week date) t) created))
        (setq date (ff/worktime--add-days (ff/worktime--week-start date) 7)))
      (when (and created (not no-update) (alist-get year ff/worktime-daily-target))
        (dolist (m created) (ff/worktime--update-block-at m))
        (ff/worktime--update-block-at (ff/worktime--find-year year))))
    (dolist (m created) (set-marker m nil))
    (and created t)))

(defun ff/worktime--sort-weeks (year)
  "Sort the week headings of YEAR in descending order."
  (when-let* ((ypos (ff/worktime--find-year year)))
    (save-excursion
      (goto-char ypos)
      (when (save-excursion (org-goto-first-child))
        (org-sort-entries nil ?R nil nil "WEEK_START")))))

(defun ff/worktime--mark-day (date tag &optional name)
  "Tag the day DATE with TAG and store NAME as HOLIDAY property."
  (ff/worktime--goto-day date)
  (org-toggle-tag tag 'on)
  (when name (org-entry-put nil "HOLIDAY" name)))

(defun ff/worktime--import-holidays-1 (year)
  "Create holiday headings for all public holidays of YEAR on weekdays."
  (pcase-dolist (`(,date . ,name) (ff/worktime--holidays year))
    (when (ff/worktime--workday-p date)
      (ff/worktime--mark-day date "holiday" name))))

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

(defun ff/worktime--day-info (date data target today)
  "Compute the report values of DATE from its scan DATA.
TARGET is the daily target in minutes, TODAY the current date."
  (let* ((tags (plist-get data :tags))
         (clocked (or (plist-get data :minutes) 0))
         (workday (ff/worktime--workday-p date))
         (brk (if (> clocked 0)
                  (min clocked (round (org-duration-to-minutes
                                       (or (plist-get data :break) ff/worktime-break))))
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

(defun ff/worktime--insert-table (rows)
  "Insert ROWS (lists of strings or `hline') as an aligned Org table."
  (let ((start (point)))
    (dolist (r rows)
      (insert (if (eq r 'hline)
                  "|-"
                (concat "| " (mapconcat #'identity r " | ") " |"))
              "\n"))
    (save-excursion (goto-char start) (org-table-align))))

(defun ff/worktime--balance-table (infos)
  "Insert the total/target/balance table for INFOS."
  (let ((total (+ (ff/worktime--sum infos :work)
                  (ff/worktime--sum infos :vacation)
                  (ff/worktime--sum infos :holiday)))
        (target (ff/worktime--sum infos :target)))
    (ff/worktime--insert-table
     `(("Total" "Target" "Balance" "Missing")
       hline
       (,(ff/worktime--hm total) ,(ff/worktime--hm target)
        ,(ff/worktime--hm (- total target) t)
        ,(number-to-string (ff/worktime--count infos :missing)))))))

(defun ff/worktime--week-report (hpos days)
  "Insert the report of the week heading at HPOS using scanned DAYS."
  (let* ((start (or (org-entry-get hpos "WEEK_START")
                    (user-error "Week heading without WEEK_START property")))
         (year (save-excursion
                 (goto-char hpos)
                 (org-up-heading-safe)
                 (string-to-number (org-get-heading t t t t))))
         (target (ff/worktime--target year))
         (today (ff/worktime--today))
         infos)
    (dotimes (i 7)
      (let* ((date (ff/worktime--add-days start i))
             (data (gethash date days)))
        (when (and (= (ff/worktime--year date) year)
                   (ff/worktime--relevant-p date data))
          (push (ff/worktime--day-info date data target today) infos))))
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
    (ff/worktime--balance-table infos)))

(defun ff/worktime--year-report (hpos days)
  "Insert the report of the year heading at HPOS using scanned DAYS."
  (let* ((year (string-to-number (save-excursion
                                   (goto-char hpos)
                                   (org-get-heading t t t t))))
         (target (ff/worktime--target year))
         (today (ff/worktime--today))
         (date (format "%d-01-01" year))
         (months (make-vector 13 nil))
         rows all)
    (while (= (ff/worktime--year date) year)
      (let ((data (gethash date days)))
        (when (ff/worktime--relevant-p date data)
          (let ((info (ff/worktime--day-info date data target today))
                (m (string-to-number (substring date 5 7))))
            (when (or (not (string> date today)) data)
              (aset months m (cons info (aref months m))))
            (push info all))))
      (setq date (ff/worktime--add-days date 1)))
    (dotimes (i 12)
      (when-let* ((infos (aref months (1+ i))))
        (let ((work (ff/worktime--sum infos :work))
              (vac (ff/worktime--sum infos :vacation))
              (hol (ff/worktime--sum infos :holiday))
              (tgt (ff/worktime--sum infos :target)))
          (push (list (ff/worktime--format
                       (ff/worktime--time (format "%d-%02d-01" year (1+ i))) "%B")
                      (ff/worktime--hm work) (ff/worktime--hm vac) (ff/worktime--hm hol)
                      (ff/worktime--hm (+ work vac hol)) (ff/worktime--hm tgt)
                      (ff/worktime--hm (- (+ work vac hol) tgt) t)
                      (number-to-string (ff/worktime--count infos :missing)))
                rows))))
    (let* ((work (ff/worktime--sum all :work))
           (vac (ff/worktime--sum all :vacation))
           (hol (ff/worktime--sum all :holiday))
           (tgt (ff/worktime--sum all :target)))
      (ff/worktime--insert-table
       (append
        '(("Month" "Work" "Vacation" "Holidays" "Total" "Target" "Balance" "Missing")
          hline)
        (nreverse rows)
        `(hline
          ("Total" ,(ff/worktime--hm work) ,(ff/worktime--hm vac) ,(ff/worktime--hm hol)
           ,(ff/worktime--hm (+ work vac hol)) ,(ff/worktime--hm tgt)
           ,(ff/worktime--hm (- (+ work vac hol) tgt) t)
           ,(number-to-string (ff/worktime--count all :missing))))))
      (insert "\n")
      (ff/worktime--insert-table
       `(("Category" "Days" "Hours")
         hline
         ("Work" ,(number-to-string (ff/worktime--count all :work)) ,(ff/worktime--hm work))
         ("Vacation" ,(format "%g" (ff/worktime--sum all :vacation-days)) ,(ff/worktime--hm vac))
         ("Public holidays" ,(number-to-string (ff/worktime--count all :holiday)) ,(ff/worktime--hm hol))
         hline
         ("Total" "" ,(ff/worktime--hm (+ work vac hol))))))))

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
      (pcase (plist-get params :worktime)
        ('week (ff/worktime--week-report hpos days))
        ('year (ff/worktime--year-report hpos days))
        (kind (user-error "Unknown :worktime report %S" kind))))))

;; -------------------------------------------------------------------
;; Commands
;; -------------------------------------------------------------------
(defun ff/worktime-open ()
  "Open the worktime file."
  (interactive)
  (pop-to-buffer (ff/worktime--ensure-file)))

(defun ff/worktime-clock-in ()
  "Clock in on today's heading, creating year, week and day as needed."
  (interactive)
  (let ((date (ff/worktime--today)))
    (ff/worktime--target (ff/worktime--year date))
    (ff/worktime--with-file
      (ff/worktime--goto-day date)
      (let* ((tags (org-get-tags nil t))
             (kind (cond ((member "holiday" tags) "a holiday")
                         ((member "vacation" tags) "a vacation day"))))
        (when (and kind (not (y-or-n-p (format "%s is %s.  Clock in anyway? " date kind))))
          (user-error "Aborted")))
      (org-clock-in)
      (save-buffer))))

(defun ff/worktime-clock-out (&optional no-break)
  "Clock out and refresh the reports.
With prefix argument NO-BREAK, do not subtract a break for that day."
  (interactive "P")
  (unless (org-clocking-p) (user-error "No running clock"))
  (let ((buf (marker-buffer org-clock-hd-marker))
        (hd (copy-marker org-clock-hd-marker))
        (inhibit-read-only t))
    (org-clock-out)
    (with-current-buffer buf
      (save-excursion
        (save-restriction
          (widen)
          (goto-char hd)
          (when no-break (org-entry-put nil "BREAK" "0:00"))
          (when-let* ((date (ff/worktime--day-key))
                      ((file-equal-p (buffer-file-name) (ff/worktime--file))))
            (ff/worktime--refresh date))))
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

(defun ff/worktime-add-entry (date start end &optional no-break)
  "Add a clock entry on DATE from START to END (HH:MM).
With prefix argument NO-BREAK, do not subtract a break for that day."
  (interactive (list (org-read-date nil nil nil "Day: ")
                     (ff/worktime--read-time "Start (HH:MM): ")
                     (ff/worktime--read-time "End (HH:MM): ")
                     current-prefix-arg))
  (unless (string< start end) (user-error "End must be after start"))
  (cl-flet ((ts (hm) (ff/worktime--format
                      (ff/worktime--time date (string-to-number (substring hm 0 2))
                                         (string-to-number (substring hm 3 5)))
                      "[%Y-%m-%d %a %H:%M]")))
    (ff/worktime--with-file
      (ff/worktime--goto-day date)
      (when no-break (org-entry-put nil "BREAK" "0:00"))
      (org-clock-find-position nil)
      (insert-before-markers-and-inherit "\n")
      (backward-char 1)
      (indent-according-to-mode)
      (insert org-clock-string " " (ts start) "--" (ts end))
      (org-clock-update-time-maybe)
      (ff/worktime--refresh date)
      (save-buffer))))

(defun ff/worktime-add-vacation (from to)
  "Mark all weekdays from FROM to TO that are not holidays as vacation.
If the range contains one of `ff/worktime-half-vacation-days', the
others of that year are booked as well."
  (interactive (list (org-read-date nil nil nil "Vacation from: ")
                     (org-read-date nil nil nil "Vacation to: ")))
  (when (string> from to) (user-error "End date before start date"))
  (let ((date from) (n 0) dates cache)
    (while (not (string> date to))
      (push date dates)
      (let ((halves (ff/worktime--half-vacation-dates (ff/worktime--year date))))
        (when (member date halves)
          (setq dates (append halves dates))))
      (setq date (ff/worktime--add-days date 1)))
    (ff/worktime--with-file
      (dolist (date (sort (delete-dups dates) #'string<))
        (let* ((year (ff/worktime--year date))
               (hols (or (alist-get year cache)
                         (setf (alist-get year cache) (ff/worktime--holidays year)))))
          (when (and (ff/worktime--workday-p date) (not (assoc date hols)))
            (ff/worktime--goto-day date)
            (let ((tags (org-get-tags nil t)))
              (unless (or (member "holiday" tags) (member "vacation" tags))
                (org-toggle-tag "vacation" 'on)
                (setq n (+ n (ff/worktime--vacation-share date))))))))
      (ff/worktime--update-all)
      (save-buffer))
    (message "%g vacation day(s) added" n)))

(defun ff/worktime-add-holiday (date name)
  "Mark DATE as public holiday called NAME."
  (interactive (list (org-read-date nil nil nil "Holiday: ")
                     (read-string "Name: ")))
  (ff/worktime--with-file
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

(defun ff/worktime-update-reports ()
  "Update all reports in the worktime file.
Missing weeks of all years up to today are created first and the weeks
are sorted with the newest on top."
  (interactive)
  (ff/worktime--with-file
    (let ((this-year (ff/worktime--year (ff/worktime--today)))
          years)
      (save-excursion
        (goto-char (point-min))
        (while (re-search-forward "^\\* \\([0-9]\\{4\\}\\)[ \t]*$" nil t)
          (push (string-to-number (match-string 1)) years)))
      (dolist (y years)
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
          (ff/worktime--update-block-at (point))))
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
              (date (format "%d-01-01" year)))
          (while (and (= (ff/worktime--year date) year) (string< date today))
            (let* ((data (gethash date days))
                   (info (ff/worktime--day-info date data target today))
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
  "m" #'ff/worktime-list-missing
  "r" #'ff/worktime-update-reports
  "u" #'ff/worktime-update-section
  "f" #'ff/worktime-open)

(keymap-global-set "C-c w" ff/worktime-map)

(provide 'ff-worktime)

;;; ff-worktime.el ends here
