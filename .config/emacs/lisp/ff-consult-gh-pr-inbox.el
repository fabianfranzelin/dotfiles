;;; ff-consult-gh-pr-inbox.el --- Inbox filter for PRs to be acted on  -*- lexical-binding: t; -*-

;;; Commentary:
;; Provides an inbox for PRs that require action from the user.
;; It extends the consult-gh package
;;
;; Usage:
;;   M-x ff/consult-gh-pr-inbox
;;
;; To filter by specific user/repo:
;;   (setq ff/consult-gh-pr-inbox-user "fabian-franzelin_pace")
;;   (setq ff/consult-gh-pr-inbox-repo "bosch-rbadas/aos")
;;
;; Or use let-binding:
;;   (let ((ff/consult-gh-pr-inbox-user "fabian-franzelin_pace")
;;         (ff/consult-gh-pr-inbox-repo "bosch-rbadas/aos"))
;;     (ff/consult-gh-pr-inbox))

;;; Code:

(require 'consult-gh)

(defcustom ff/consult-gh-pr-inbox-user "@me"
  "User to filter PRs for in `ff/consult-gh-pr-inbox'.

Use \"@me\" for the currently authenticated user, or specify a
GitHub username like \"fabian-franzelin_pace\"."
  :group 'consult-gh
  :type 'string)

(defcustom ff/consult-gh-pr-inbox-repo nil
  "Repository to filter PRs for in `ff/consult-gh-pr-inbox'.

When nil, search across all repositories.
When set, should be in \"owner/repo\" format, e.g. \"PACE-INT/aos\"."
  :group 'consult-gh
  :type '(choice (const :tag "All repositories" nil)
                 (string :tag "Repository (owner/repo)")))

(defun ff/consult-gh--pr-inbox-shell-join (args)
  "Join ARGS into a shell command string using single-quoting.
Each argument is wrapped in single quotes so that special characters
like #, @, |, and parentheses are passed through literally."
  (mapconcat (lambda (arg)
               (concat "'" (replace-regexp-in-string "'" "'\\\\''" arg) "'"))
             args " "))

(defun ff/consult-gh--pr-inbox-get-host ()
  "Get the GitHub host, initializing auth if needed.
Falls back to `consult-gh-default-host' if auth cannot be determined."
  (or (consult-gh--auth-account-host)
      (progn
        (consult-gh--auth-current-active-account)
        (consult-gh--auth-account-host))
      consult-gh-default-host))

(defconst ff/consult-gh--pr-inbox-separator
  "\\u2006\\u2006\\u2006\\u2006\\u2006\\u2006"
  "Field separator expected by `consult-gh--search-dashboard-transform'.")

(defconst ff/consult-gh--pr-inbox-not-approved-filter
  (concat ".data.viewer.login as $login"
          " | .data.search.nodes[]"
          " | select(.latestReviews.nodes | map(select(.author.login == $login and .state == \"APPROVED\")) | length == 0)")
  "Jq filter selecting PRs that the viewer has not approved.")

(defconst ff/consult-gh--pr-inbox-stalled-filter
  (concat ".data.viewer.login as $login"
          " | .data.search.nodes[]"
          " | {pr: ., userReviews: [.reviews.nodes[] | select(.author.login == $login)]}"
          " | select([.userReviews[] | select(.state == \"DISMISSED\")] | length > 0)"
          " | {pr: .pr,"
          " lastDismissed: ([.userReviews[] | select(.state == \"DISMISSED\") | .submittedAt] | max),"
          " lastApproved: ([.userReviews[] | select(.state == \"APPROVED\") | .submittedAt] | max // \"\")}"
          " | select(.lastApproved == \"\" or .lastApproved < .lastDismissed)"
          " | .pr")
  "Jq filter selecting PRs whose approval by the viewer was dismissed.")

(defun ff/consult-gh--pr-inbox-command (search-query reviews-field select-filter reason)
  "Return the command listing PRs for the inbox.

SEARCH-QUERY: GitHub search query; the repository filter of
`ff/consult-gh-pr-inbox-repo' is appended.
REVIEWS-FIELD: GraphQL selection for the reviews of a PR.
SELECT-FILTER: jq filter that emits the selected PR nodes.
REASON: text shown as reason for each candidate."
  (let* ((limit (format "%s" (min consult-gh-pr-maxnum 100)))
         (gh (car consult-gh-args))
         (sep ff/consult-gh--pr-inbox-separator)
         (repo ff/consult-gh-pr-inbox-repo)
         (query (concat search-query " sort:updated"
                        (when repo (concat " repo:" repo))))
         (graphql-query (format (concat
                                 "{viewer{login}"
                                 " search(query:\"%s\",type:ISSUE,first:%s){"
                                 "nodes{...on PullRequest{"
                                 "number repository{nameWithOwner} title state updatedAt url"
                                 " labels(first:10){nodes{name}}"
                                 " comments{totalCount} "
                                 reviews-field
                                 "}}}}")
                                query limit))
         (jq-filter (concat
                     select-filter
                     " | \"true" sep "\" + .repository.nameWithOwner + \"" sep "\" + .title + \"" sep "\" + (.number|tostring)"
                     " + \"" sep "\" + .state + \"" sep "\" + .updatedAt"
                     " + \"" sep "\" + (if (.labels.nodes | length) > 0 then \"[\" + ([.labels.nodes[] | \"map[name:\" + .name + \"]\"] | join(\" \")) + \"]\" else \"\" end)"
                     " + \"" sep "\" + .url + \"" sep "\" + (.comments.totalCount|tostring)"
                     " + \"" sep reason "\""))
         (script (concat
                  (ff/consult-gh--pr-inbox-shell-join
                   (list gh "api" "graphql" "-f" (concat "query=" graphql-query)
                         "--jq" jq-filter))
                  " 2>/dev/null")))
    (cons (list "bash" "-c" script) nil)))

(defun ff/consult-gh--pr-inbox-user-reason (fmt-me fmt-user)
  "Return FMT-ME for \"@me\", else FMT-USER formatted with the user."
  (let ((user (or ff/consult-gh-pr-inbox-user "@me")))
    (if (string= user "@me") fmt-me (format fmt-user user))))

(defun ff/consult-gh--pr-inbox-assigned-builder (_input)
  "Find open non-draft PRs assigned to the configured user, excluding approved ones."
  (let ((user (or ff/consult-gh-pr-inbox-user "@me")))
    (ff/consult-gh--pr-inbox-command
     (concat "is:pr is:open assignee:" user " -is:draft")
     "latestReviews(first:50){nodes{author{login}state}}"
     ff/consult-gh--pr-inbox-not-approved-filter
     (ff/consult-gh--pr-inbox-user-reason "Assigned to me" "Assigned to %s"))))

(defun ff/consult-gh--pr-inbox-mentions-builder (_input)
  "Find open PRs that mention the configured user, excluding approved ones."
  (let ((user (or ff/consult-gh-pr-inbox-user "@me")))
    (ff/consult-gh--pr-inbox-command
     (concat "is:pr is:open mentions:" user)
     "latestReviews(first:50){nodes{author{login}state}}"
     ff/consult-gh--pr-inbox-not-approved-filter
     (ff/consult-gh--pr-inbox-user-reason "Mentions me" "Mentions %s"))))

(defun ff/consult-gh--pr-inbox-stalled-approvals-builder (_input)
  "Find open PRs where the configured user's approval was dismissed.

This finds PRs where GitHub dismissed the user's approval (typically due
to branch protection rules when new commits are pushed) and the user has
not re-approved since.  PRs authored by the user are excluded."
  (let ((user (or ff/consult-gh-pr-inbox-user "@me")))
    (ff/consult-gh--pr-inbox-command
     (concat "is:pr is:open reviewed-by:" user " -is:draft -author:" user)
     "reviews(first:100){nodes{author{login}state submittedAt}}"
     ff/consult-gh--pr-inbox-stalled-filter
     "Stalled approval")))

(defun ff/consult-gh--pr-inbox-source (name narrow builder)
  "Return a `consult--multi' source NAME with NARROW key using BUILDER."
  (list :name name
        :narrow narrow
        :async (consult--process-collection builder
                 :transform (consult--async-transform #'consult-gh--search-dashboard-transform)
                 :min-input 0)
        :async-wrap (lambda (sink) (lambda (action)
                                     (if (stringp action)
                                         (funcall sink (propertize action 'consult--force t))
                                       (funcall sink action))))
        :group #'consult-gh--dashboard-group
        :state #'consult-gh--dashboard-state
        :require-match t
        :category 'consult-gh-prs
        :preview-key consult-gh-preview-key
        :sort t))

(defvar ff/consult-gh--pr-inbox-assigned-source
  (ff/consult-gh--pr-inbox-source "Assigned to me (non-draft)" ?a
                                  #'ff/consult-gh--pr-inbox-assigned-builder)
  "Source for PRs assigned to user (open, non-draft).")

(defvar ff/consult-gh--pr-inbox-mentions-source
  (ff/consult-gh--pr-inbox-source "Mentions me" ?m
                                  #'ff/consult-gh--pr-inbox-mentions-builder)
  "Source for PRs that mention user.")

(defvar ff/consult-gh--pr-inbox-stalled-approvals-source
  (ff/consult-gh--pr-inbox-source "Stalled approvals" ?s
                                  #'ff/consult-gh--pr-inbox-stalled-approvals-builder)
  "Source for PRs where the user's approval has gone stale.")

(defcustom ff/consult-gh-pr-inbox-sources
  (list 'ff/consult-gh--pr-inbox-assigned-source
        'ff/consult-gh--pr-inbox-mentions-source
        'ff/consult-gh--pr-inbox-stalled-approvals-source)
  "A list of sources for `ff/consult-gh-pr-inbox'.

Each source in this list is a plist that can be passed to `consult--multi'.
For an example see `ff/consult-gh--pr-inbox-assigned-source'."
  :group 'consult-gh
  :type '(repeat symbol))

;;;###autoload
(defun ff/consult-gh-pr-inbox (&optional initial noaction prompt)
  "List actionable PRs for the configured user.

Shows three categories of PRs:
- PRs assigned to `ff/consult-gh-pr-inbox-user' that are open and not
  in draft state
- PRs where someone @mentioned `ff/consult-gh-pr-inbox-user'
- PRs previously approved by `ff/consult-gh-pr-inbox-user' where new
  commits caused the approval to become stale

PRs already approved by the user are excluded.  By default, searches
for \"@me\" (current authenticated user) across all repos.  Set
`ff/consult-gh-pr-inbox-repo' to restrict the search to a repository.

Upon selection of a candidate either
 - if NOACTION is non-nil  candidate is returned
 - if NOACTION is nil      candidate is passed to `consult-gh-pr-action'

INITIAL is an optional arg for the initial input in the minibuffer.

If PROMPT is non-nil, use it as the query prompt.

Use narrow keys to filter results:
   \\`a' - Show only PRs assigned to me (non-draft)
   \\`m' - Show only PRs that mention me
   \\`s' - Show only PRs with stalled approvals"
  (interactive)
  (let ((sel (consult-gh-with-host
              (ff/consult-gh--pr-inbox-get-host)
              (consult--multi ff/consult-gh-pr-inbox-sources
                              :prompt (or prompt "PR Inbox: ")
                              :initial initial
                              :group #'consult-gh--dashboard-group
                              :history '(:input consult-gh--dashboard-history)
                              :sort nil))))
    ;; Track repos/orgs in history
    (when-let* ((reponame (and (stringp (car sel))
                               (get-text-property 0 :repo (car sel)))))
      (add-to-history 'consult-gh--known-repos-list reponame))
    (when-let* ((username (and (stringp (car sel))
                               (get-text-property 0 :user (car sel)))))
      (add-to-history 'consult-gh--known-orgs-list username))
    (if noaction
        sel
      (and (stringp (car sel))
           (funcall consult-gh-pr-action (car sel))))))

(provide 'ff-consult-gh-pr-inbox)

;;; ff-consult-gh-pr-inbox.el ends here
