;;; org-roam-pi.el --- Pure Elisp API for pi's org-roam memory extension -*- lexical-binding: t; -*-

;;; Commentary:

;; Zero-DB interface to org-roam for the pi coding agent.
;; All node discovery, link traversal, and queries use file scanning + org-element.
;; All public functions return JSON-encoded strings suitable for
;; `emacsclient --eval' consumption.

;;; Code:

(require 'json)
(require 'seq)
(require 'subr-x)
(require 'cl-lib)
(require 'org)
(require 'org-element)
(require 'epa-file)

;;;; Debug Logging
;; Set env var ORG_ROAM_PI_MEMORY_DEBUG=true to log to /tmp/org-roam-pi-memory-debug.log
(defvar org-roam-pi--debug-log nil
  "Path to debug log file (set at runtime).")
(defvar org-roam-pi--context-log nil
  "Path to context memory log file (set at runtime).")

(defun org-roam-pi-set-debug-logs (log-file context-file)
  "Set debug log paths from config, expanding ~ if needed."
  (setq org-roam-pi--debug-log (expand-file-name log-file)
        org-roam-pi--context-log (expand-file-name context-file)))

(defun org-roam-pi--init-logs ()
  "Initialize log file paths using `make-temp-file'."
  (unless org-roam-pi--debug-log
    (setq org-roam-pi--debug-log (make-temp-file "org-roam-pi-memory-debug-" nil ".log")))
  (unless org-roam-pi--context-log
    (setq org-roam-pi--context-log (make-temp-file "org-roam-pi-memory-context-" nil ".log"))))

(defun org-roam-pi--dbg (msg)
  "Log MSG to debug file if ORG_ROAM_PI_MEMORY_DEBUG is set."
  (when (string-equal (or (getenv "ORG_ROAM_PI_MEMORY_DEBUG") "") "true")
    (with-temp-buffer
      (insert (format "[%s] [elisp] %s\n" (current-time-string) msg))
      (write-region (point-min) (point-max)
                    org-roam-pi--debug-log nil 'silent))))

;;;; Configuration

(defcustom org-roam-pi-directory (expand-file-name "~/git/ar-org/zettelkasten/")
  "Org-roam directory used by pi tools."
  :type 'string
  :group 'org-roam)

(defcustom org-roam-pi-gpg-encrypt-to '("a.richiardi.work@gmail.com")
  "GPG recipients for encrypting new notes."
  :type '(repeat string)
  :group 'org-roam)

(defcustom org-roam-pi-author "Andrea Richiardi"
  "Author name written to #+AUTHOR in new top-level files."
  :type 'string
  :group 'org-roam)

(defcustom org-roam-pi-journal-directory "journal"
  "Journal directory relative to `org-roam-pi-directory'."
  :type 'string
  :group 'org-roam)

(defcustom org-roam-pi-entry-nodes '("Me")
  "Entry node titles for memory context."
  :type '(repeat string)
  :group 'org-roam)

(defcustom org-roam-pi-entry-node-cap 5
  "Maximum entry nodes to include in memory context."
  :type 'integer
  :group 'org-roam)

(defcustom org-roam-pi-journal-recent-days 7
  "Days of journal content to decrypt and include (full text)."
  :type 'integer
  :group 'org-roam)

(defcustom org-roam-pi-journal-titles-only-days 14
  "Days of journal entries to show titles-only for."
  :type 'integer
  :group 'org-roam)

(defcustom org-roam-pi-ambient-cap-chars 10000
  "Maximum characters for ambient memory context."
  :type 'integer
  :group 'org-roam)

(defcustom org-roam-pi-include-open-todos t
  "Whether to include open TODOs in memory context."
  :type 'boolean
  :group 'org-roam)


;;;; Internal node representation

;; Nodes are plain alists with keys:
;;   title id file level todo priority tags aliases properties refs

(defvar org-roam-pi--node-cache nil
  "Cache of all scanned nodes. Invalidated on each public call.")

(defvar org-roam-pi--link-cache nil
  "Cache of (source-id . (dest-id ...)) link map. Invalidated on each public call.")


;;;; Bootstrap

(defun org-roam-pi--json-get (cfg key)
  "Get KEY from CFG plist, converting JSON arrays to proper lists.
When Emacs reads JSON as plist, arrays become vectors like [\"a\" \"b\"].
This function converts them to Elisp lists."
  (let ((val (plist-get cfg key)))
    (if (vectorp val)
        (append val nil)
      val)))

(defun org-roam-pi-apply-config (config-path)
  "Read CONFIG-PATH (JSON) and apply all org-roam-pi settings.
Called once at extension start before any other function.
When CONFIG-PATH does not exist, keep the built-in defaults."
  (let ((cfg (when (file-exists-p config-path)
               (with-temp-buffer
                 (insert-file-contents config-path)
                 (let (json-object-type)
                   (setf json-object-type 'plist)
                   (json-read))))))
    (when (and cfg (org-roam-pi--json-get cfg :roam-directory))
      (setq org-roam-pi-directory (expand-file-name (org-roam-pi--json-get cfg :roam-directory))))
    (when (org-roam-pi--json-get cfg :gpg-encrypt-to)
      (setq org-roam-pi-gpg-encrypt-to (org-roam-pi--json-get cfg :gpg-encrypt-to)))
    (when (org-roam-pi--json-get cfg :journal-directory)
      (setq org-roam-pi-journal-directory (org-roam-pi--json-get cfg :journal-directory)))
    (when (org-roam-pi--json-get cfg :entry-nodes)
      (setq org-roam-pi-entry-nodes (org-roam-pi--json-get cfg :entry-nodes)))
    (when (org-roam-pi--json-get cfg :entry-node-cap)
      (setq org-roam-pi-entry-node-cap (org-roam-pi--json-get cfg :entry-node-cap)))
    (when (org-roam-pi--json-get cfg :ambient-cap-chars)
      (setq org-roam-pi-ambient-cap-chars (org-roam-pi--json-get cfg :ambient-cap-chars)))
    (when (org-roam-pi--json-get cfg :journal-recent-days)
      (setq org-roam-pi-journal-recent-days (org-roam-pi--json-get cfg :journal-recent-days)))
    (when (org-roam-pi--json-get cfg :journal-titles-only-days)
      (setq org-roam-pi-journal-titles-only-days (org-roam-pi--json-get cfg :journal-titles-only-days)))
    (when (org-roam-pi--json-get cfg :include-open-todos)
      (setq org-roam-pi-include-open-todos (org-roam-pi--json-get cfg :include-open-todos)))
    ;; Debug log paths from config (fall back to make-temp-file if not set)
    (let ((debug-cfg (org-roam-pi--json-get cfg :debug)))
      (if (and debug-cfg (plist-get debug-cfg :log-file) (plist-get debug-cfg :context-file))
          (org-roam-pi-set-debug-logs
           (plist-get debug-cfg :log-file)
           (plist-get debug-cfg :context-file))
        (org-roam-pi--init-logs)))))

(defun org-roam-pi--bootstrap ()
  "Ensure org-roam directory is set and caches are fresh."
  (org-roam-pi--init-logs)

  (org-roam-pi--scan-nodes))


;;;; JSON helpers

(defun org-roam-pi--json (obj)
  "Return OBJ as a JSON string.
Converts nil/empty-list to an empty vector so the output is [] instead of null."
  (json-encode (if (or (null obj) (and (listp obj) (not obj)))
                    []
                  obj)))

(defun org-roam-pi--error (msg)
  "Return an error JSON object with MSG."
  (org-roam-pi--json `(("error" . ,msg))))


;;;; DB helpers — query org-roam SQLite via emacsql

(defun org-roam-pi--db-strip-quotes (val)
  "Strip embedded double quotes from VAL (org-roam DB stores strings with literal quotes)."
  (if (stringp val)
      (replace-regexp-in-string "^\"\|\"$" "" val)
    val))

(defun org-roam-pi--db-path ()
  "Return the org-roam DB file path from Emacs config, or nil.
Reads org-roam-db-location when bound. Returns nil when the variable is
unbound or the file does not exist, so a stale or missing DB is treated as
unavailable instead of being created empty by emacsql."
  (if (boundp 'org-roam-db-location)
      (let ((path (expand-file-name org-roam-db-location)))
        (when (file-exists-p path)
          path))
    nil))

(defun org-roam-pi--db-available-p ()
  "Return non-nil if org-roam DB can be queried via emacsql."
  (ignore-errors
    (and (require 'org-roam-db nil t)
         (fboundp 'org-roam-db-query)
         (fboundp 'emacsql)
         (org-roam-pi--db-path)
         t)))

(defun org-roam-pi--parse-properties (props-str)
  "Parse PROPS-STR (plist stored in DB) into an alist, stripping quotes."
  (if (not (stringp props-str))
      nil
    (let ((pairs '())
          (key nil)
          (tokens (split-string props-str "\\s+" t "[^ ]*")))
      (dolist (tok tokens)
        (setq tok (org-roam-pi--db-strip-quotes tok))
        (if key
            (progn
              (push (cons key tok) pairs)
              (setq key nil))
          (setq key tok)))
      (nreverse pairs))))

(defun org-roam-pi--db-node-list ()
  "Fetch all nodes from org-roam DB as a list of alists.
Returns nil if DB is unavailable."
  (unless (org-roam-pi--db-available-p)
    nil)
  (let* ((db (ignore-errors (org-roam-db)))
         (rows (if db
                   (org-roam-db-query [:select [id title file level todo priority properties]
                                      :from nodes])
                 nil)))
    (when rows
      (mapcar (lambda (row)
                (let ((id (nth 0 row))
                      (title (nth 1 row))
                      (file (nth 2 row))
                      (level (nth 3 row))
                      (todo (nth 4 row))
                      (priority (nth 5 row))
                      (properties (nth 6 row)))
                  (list (cons 'id id)
                        (cons 'title (org-roam-pi--db-strip-quotes title))
                        (cons 'file (org-roam-pi--db-strip-quotes file))
                        (cons 'level level)
                        (cons 'todo (or (org-roam-pi--db-strip-quotes todo) ""))
                        (cons 'priority (or (org-roam-pi--db-strip-quotes priority) ""))
                        (cons 'tags nil)
                        (cons 'aliases nil)
                        (cons 'refs nil)
                        (cons 'properties (org-roam-pi--parse-properties properties)))))
              rows))))

(defun org-roam-pi--db-node-from-id (id)
  "Fetch a single node from DB by ID. Returns alist or nil."
  (unless (org-roam-pi--db-available-p)
    nil)
  (let* ((db (ignore-errors (org-roam-db)))
         (row (if db
                  (car (org-roam-db-query [:select [id title file level todo priority properties]
                                          :from nodes
                                          :where (= id $s1)]
                                         id))
                nil)))
    (when row
      (let ((title (nth 1 row))
            (file (nth 2 row))
            (level (nth 3 row))
            (todo (nth 4 row))
            (priority (nth 5 row))
            (properties (nth 6 row)))
        (list (cons 'id id)
              (cons 'title (org-roam-pi--db-strip-quotes title))
              (cons 'file (org-roam-pi--db-strip-quotes file))
              (cons 'level level)
              (cons 'todo (or (org-roam-pi--db-strip-quotes todo) ""))
              (cons 'priority (or (org-roam-pi--db-strip-quotes priority) ""))
              (cons 'tags nil)
              (cons 'aliases nil)
              (cons 'refs nil)
              (cons 'properties (org-roam-pi--parse-properties properties)))))))

(defun org-roam-pi--db-node-from-title (title)
  "Fetch a node from DB by TITLE or alias. Returns alist or nil."
  (unless (org-roam-pi--db-available-p)
    nil)
  (let* ((db (ignore-errors (org-roam-db)))
         (matches (if db
                      (append
                       (mapcar #'car (org-roam-db-query [:select [id] :from nodes :where (= title $s1)] title))
                       (mapcar #'car (org-roam-db-query [:select [node-id] :from aliases :where (= alias $s1)] title)))
                    nil)))
    (when-let* ((nid (car matches))
                (node (org-roam-pi--db-node-from-id nid)))
      node)))


;;;; Read file content (with GPG decryption via epa-file)

(defun org-roam-pi--read-file (file-path)
  "Read FILE-PATH contents, decrypting .gpg files transparently.
Returns the string content or nil on error."
  (if (not (file-exists-p file-path))
      nil
    (condition-case err
        (with-temp-buffer
          (insert-file-contents file-path)
          (buffer-substring-no-properties (point-min) (point-max)))
      ((error)
       (message "org-roam-pi: failed to read %s: %s" file-path (error-message-string err))
       nil))))

(defmacro org-roam-pi--with-org-buffer (content &rest body)
  "Insert CONTENT into a temporary Org buffer, then evaluate BODY.
BODY runs in the buffer and its value is returned. Set `org-mode' with
`delay-mode-hooks', so the user's `org-mode-hook' does not run. This
avoids starting slow modes such as `flyspell-mode' in throwaway buffers.
Kill the buffer when BODY exits."
  (declare (indent 1) (debug t))
  `(with-temp-buffer
     (insert ,content)
     (delay-mode-hooks
       (org-mode)
       ,@body)))


;;;; Walk org files in roam directory

(defun org-roam-pi--all-org-files ()
  "Return list of all .org and .org.gpg files under org-roam directory."
  (let ((files '()))
    (dolist (f (directory-files-recursively org-roam-pi-directory "\\(\\.org\\|\\.org\\.gpg\\)$"))
      (push f files))
    files))


;;;; Parse a single file into node alists

(defun org-roam-pi--extract-props (headline)
  "Extract properties drawer from HEADLINE as an alist."
  (let* ((props-drawer (org-element-map headline 'property-drawer #'identity))
         (entries (when props-drawer (org-element-contents (car props-drawer))))
         (pairs '()))
    (dolist (entry entries)
      (when (eq (org-element-type entry) 'node-property)
        (let ((key (org-element-property :key entry))
              (val (org-element-property :value entry)))
          (when key
            (push (cons key (or val "")) pairs)))))
    (when pairs pairs)))

(defun org-roam-pi--headline-to-node (headline file-path)
  "Convert org-element HEADLINE to a node alist for FILE-PATH.
Returns nil if headline has no ID property."
  (let* ((props (org-roam-pi--extract-props headline))
         (id (cdr (assoc "ID" props))))
    (if (not id)
        nil
      (let* ((raw-title (org-element-property :raw-value headline))
             (level (org-element-property :level headline))
             (todo-kw (org-element-property :todo-keyword headline))
             (priority (org-element-property :priority headline))
             (aliases-raw (cdr (assoc "ROAM_ALIASES" props)))
             (aliases (when aliases-raw
                        (split-string aliases-raw "," t "[ \t]*,[ \t]*")))
             (refs-raw (cdr (assoc "ROAM_REFS" props)))
             (refs (when refs-raw
                     (split-string refs-raw "," t "[ \t]*,[ \t]*")))
             (tags-prop (cdr (assoc "TAGS" props)))
             (tags (when tags-prop
                     (split-string tags-prop ":" t "[ \t]*:[ \t]*"))))
        `((title . ,(or raw-title ""))
          (id . ,id)
          (file . ,file-path)
          (level . ,level)
          (todo . ,(or todo-kw ""))
          (priority . ,(if priority (char-to-string priority) ""))
          (tags . ,(or tags '()))
          (aliases . ,(or aliases '()))
          (refs . ,(or refs '()))
          (properties . ,props))))))

(defun org-roam-pi--extract-file-node (content file-path)
  "Extract file-level node from CONTENT string if it has an ID property.
Uses regex to find :PROPERTIES: drawer at top of file.
Returns a node alist or nil." 
  (with-temp-buffer
    (insert content)
    (goto-char (point-min))
    (if (not (re-search-forward "^:PROPERTIES:" nil t))
        nil
      ;; Find end of properties drawer and extract keys within bounds
      (let* ((drawer-end (save-excursion (re-search-forward "^:END:" nil t)))
             (props '())
             id title)
        (when drawer-end
          (while (and (< (point) drawer-end)
                      (re-search-forward "^:\\([A-Z_-]+\\):[ \t]+\\(.*?\\)$" drawer-end t))
            (let ((key (match-string 1))
                  (val (match-string 2)))
              (push (cons key val) props)
              (when (string-equal key "ID") (setq id val)))))
        ;; Get title from #+TITLE or filename
        (goto-char (point-min))
        (when (re-search-forward "^#\\+TITLE:[ \t]+\\(.*?\\)$" nil t)
          (setq title (match-string 1)))
        (unless title
          (setq title (file-name-sans-extension (file-name-nondirectory file-path))))
        (when id
          `((title . ,title)
            (id . ,id)
            (file . ,file-path)
            (level . 0)
            (todo . "")
            (priority . "")
            (tags . ())
            (aliases . ())
            (refs . ())
            (properties . ,(nreverse props))))))))

(defun org-roam-pi--extract-node-body (node &optional max-chars)
  "Extract first-level body text from NODE's file.
Returns a string of paragraphs and bullet points, or nil if empty.
MAX-CHARS limits output length (default 500)."
  (let ((file (cdr (assoc 'file node)))
        (level (or (cdr (assoc 'level node)) 0)))
    (when file
      (let ((content (org-roam-pi--read-file file)))
        (when content
          (with-temp-buffer
            (insert content)
            (goto-char (point-min))
            (let* ((max-len (or max-chars 500))
                   (headline-title (cdr (assoc 'title node)))
                   (body-start nil)
                   (body-end nil))
              ;; Find the headline (or file start for level 0)
              (if (= level 0)
                  ;; File-level node: skip properties drawer and keywords
                  (progn
                    (when (re-search-forward "^:PROPERTIES:" nil t)
                      (when (re-search-forward "^:END:" nil t)
                        (forward-line 1)))
                    ;; Skip #+KEYWORDS until we hit content
                    (while (looking-at "#\\+")
                      (forward-line 1))
                    (setq body-start (point)))
                ;; Headline-level node: find the headline
                (when (and headline-title
                           (re-search-forward (format "^\\*+ %s$" (regexp-quote headline-title)) nil t))
                  ;; Move to line after headline
                  (forward-line 1)
                  ;; Skip property drawer if present
                  (when (looking-at ":PROPERTIES:")
                    (when (re-search-forward "^:END:" nil t)
                      (forward-line 1)))
                  (setq body-start (point))))
              ;; Extract body until next headline at same/lower level or end
              (when body-start
                (save-excursion
                  (goto-char body-start)
                  (when (re-search-forward (format "^\\*\\{1,%d\\} " (1+ level)) nil t)
                    (setq body-end (match-beginning 0))))
                (let ((raw-body (buffer-substring-no-properties 
                                 body-start 
                                 (or body-end (point-max)))))
                  ;; Clean up: remove trailing whitespace, collapse multiple newlines
                  (setq raw-body (replace-regexp-in-string "\n\\{3,\\}" "\n\n" raw-body))
                  (setq raw-body (replace-regexp-in-string "[ \t]*\n[ \t]*" "\n" raw-body))
                  (setq raw-body (string-trim raw-body))
                  ;; Truncate if needed
                  (when (> (length raw-body) max-len)
                    (setq raw-body (substring raw-body 0 max-len)))
                  raw-body)))))))))
(defun org-roam-pi--parse-file-nodes (file-path)
  "Parse FILE-PATH and return list of node alists found in it.
Includes both headline-level and file-level nodes." 
  (let ((content (org-roam-pi--read-file file-path)))
    (if (not content)
        '()
      (org-roam-pi--with-org-buffer content
        (let* ((tree (org-element-parse-buffer))
               (headlines (org-element-map tree 'headline #'identity))
               (nodes '()))
          ;; File-level node (e.g., work.org.gpg with top-level :ID:)
          (when-let* ((file-node (org-roam-pi--extract-file-node content file-path)))
            (push file-node nodes))
          ;; Headline-level nodes
          (dolist (hl headlines)
            (let ((node (org-roam-pi--headline-to-node hl file-path)))
              (when node
                (push node nodes))))
          nodes)))))

(defun org-roam-pi--scan-nodes ()
  "Build node cache from org-roam DB, falling back to file scanning."
  (setq org-roam-pi--node-cache '())
  (if-let* ((db-nodes (org-roam-pi--db-node-list)))
      (progn
        (org-roam-pi--dbg (format "scan-nodes: loaded %d nodes from DB" (length db-nodes)))
        (setq org-roam-pi--node-cache db-nodes))
    (org-roam-pi--dbg "scan-nodes: DB unavailable, falling back to file scan")
    (let ((all-files (org-roam-pi--all-org-files)))
      (dolist (f all-files)
        (dolist (node (org-roam-pi--parse-file-nodes f))
          (push node org-roam-pi--node-cache))))))

;;;; Node accessor helpers (work on our alists)

(defun org-roam-pi--node-title (node) (cdr (assoc 'title node)))
(defun org-roam-pi--node-id (node) (cdr (assoc 'id node)))
(defun org-roam-pi--node-file (node) (cdr (assoc 'file node)))
(defun org-roam-pi--node-level (node) (cdr (assoc 'level node)))
(defun org-roam-pi--node-todo (node) (cdr (assoc 'todo node)))
(defun org-roam-pi--node-priority (node) (cdr (assoc 'priority node)))
(defun org-roam-pi--node-tags (node) (cdr (assoc 'tags node)))
(defun org-roam-pi--node-aliases (node) (cdr (assoc 'aliases node)))
(defun org-roam-pi--node-refs (node) (cdr (assoc 'refs node)))
(defun org-roam-pi--node-properties (node) (cdr (assoc 'properties node)))

(defun org-roam-pi--node-list ()
  "Return all scanned nodes."
  org-roam-pi--node-cache)

(defun org-roam-pi--node-from-id (id)
  "Find a node by ID from the cache, falling back to direct DB query."
  (or (seq-find (lambda (n) (string= (cdr (assoc 'id n)) id))
                org-roam-pi--node-cache)
      (org-roam-pi--db-node-from-id id)))

(defun org-roam-pi--node-from-title (title)
  "Find a node by TITLE from the cache, falling back to direct DB query."
  (or (seq-find (lambda (n) (string= (cdr (assoc 'title n)) title))
                org-roam-pi--node-cache)
      (org-roam-pi--db-node-from-title title)))

(defun org-roam-pi--node-outgoing (node-id)
  "Return list of destination IDs linked FROM NODE-ID."
  (gethash node-id org-roam-pi--link-cache '()))

(defun org-roam-pi--node-incoming (node-id)
  "Return list of source IDs that link TO NODE-ID."
  (let ((sources '()))
    (maphash (lambda (src dests)
               (when (member node-id dests)
                 (push src sources)))
             org-roam-pi--link-cache)
    sources))

;;;; Node-to-map converter (for JSON output)

(defun org-roam-pi--node-to-map (node &optional relative-dir)
  "Convert NODE alist to a plist map for JSON output.
If RELATIVE-DIR is given, make file paths relative to it."
  (let* ((file (org-roam-pi--node-file node))
         (rel-file (if relative-dir
                       (file-relative-name file relative-dir)
                     file)))
    `((title . ,(org-roam-pi--node-title node))
      (id . ,(org-roam-pi--node-id node))
      (file . ,rel-file)
      (level . ,(org-roam-pi--node-level node))
      (todo . ,(or (org-roam-pi--node-todo node) ""))
      (priority . ,(or (org-roam-pi--node-priority node) ""))
      (tags . ,(or (org-roam-pi--node-tags node) '()))
      (aliases . ,(or (org-roam-pi--node-aliases node) '()))
      (refs . ,(or (org-roam-pi--node-refs node) '()))
      (properties . ,(or (org-roam-pi--node-properties node) '())))))

;;;; GPG encryption helper

(defun org-roam-pi--encrypt-and-save (content target-path recipients)
  "Encrypt CONTENT and write to TARGET-PATH for RECIPIENTS.
Returns t on success, error string on failure."
  (let* ((dir (file-name-directory target-path))
         (tmp-file (make-temp-file "org-roam-pi" nil ".org")))
    (if (not (file-directory-p dir))
        (make-directory dir t))
    (with-temp-buffer
      (insert content)
      (write-region (point-min) (point-max) tmp-file nil 'nomesg))
    (unwind-protect
        (condition-case err
            (progn
              (call-process "gpg" nil '(t nil) nil
                            "--batch" "--yes" "--trust-model" "always" "-e"
                            (mapconcat (lambda (r) (format "-r %s" r)) recipients " ")
                            tmp-file)
              (let ((gpg-output (concat tmp-file ".gpg")))
                (if (file-exists-p gpg-output)
                    (progn
                      (rename-file gpg-output target-path 'overwrite)
                      t)
                  (format "GPG did not produce encrypted file"))))
          ((error)
           (error-message-string err)))
      (when (file-exists-p tmp-file)
        (delete-file tmp-file))
      (when (file-exists-p (concat tmp-file ".gpg"))
        (delete-file (concat tmp-file ".gpg"))))))

;;;; Generate UUID for org IDs

(defun org-roam-pi--generate-id ()
  "Generate a random version-4 UUID string for org IDs."
  (let ((bytes (cl-loop repeat 16 collect (random 256))))
    (setf (nth 6 bytes) (logior #x40 (logand (nth 6 bytes) #x0f)))
    (setf (nth 8 bytes) (logior #x80 (logand (nth 8 bytes) #x3f)))
    (apply #'format
           "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x"
           bytes)))

;;;; Pick file for title (keyword matching)

(defun org-roam-pi--pick-file-for-title (title)
  "Pick an existing file whose title matches words in TITLE.
Returns a file path string or nil."
  (let* ((words (split-string (downcase title) "[^a-z0-9]+" t))
         (candidates '()))
    (dolist (node (org-roam-pi--node-list))
      (when (and (= (org-roam-pi--node-level node) 0)
                 (not (string-match-p "/journal/" (org-roam-pi--node-file node))))
        (let* ((file-title (downcase (org-roam-pi--node-title node)))
               (score (length (seq-filter (lambda (w) (string-match-p w file-title)) words))))
          (when (> score 0)
            (push `((title . ,(org-roam-pi--node-title node))
                    (file . ,(org-roam-pi--node-file node))
                    (score . ,score))
                  candidates)))))
    (setq candidates (seq-sort (lambda (a b)
                                 (> (cdr (assoc 'score a))
                                    (cdr (assoc 'score b))))
                               candidates))
    (when candidates
      (cdr (assoc 'file (car candidates))))))

;;;; Target, heading, and file header helpers

(defun org-roam-pi--resolve-target-file (target)
  "Resolve TARGET to an absolute file path.
TARGET is an org ID (dashed UUID) or a file path (relative to the roam directory).
Signals an error when an ID does not match any node."
  (if (string-match-p
       "\\`\\([0-9A-Fa-f]\\{8\\}-[0-9A-Fa-f]\\{4\\}-[0-9A-Fa-f]\\{4\\}-[0-9A-Fa-f]\\{4\\}-[0-9A-Fa-f]\\{12\\}\\|[0-9A-Fa-f]\\{32\\}\\)\\'"
       target)
      (let ((node (org-roam-pi--node-from-id target)))
        (if node
            (org-roam-pi--node-file node)
          (error "Node not found: %s" target)))
    (expand-file-name target org-roam-pi-directory)))

(defun org-roam-pi--find-heading (title)
  "Find a heading line matching TITLE exactly, at any level, in the current buffer.
Returns (pos . level) where POS is the start of the line and LEVEL the star
count, or nil when no heading has that title."
  (save-excursion
    (goto-char (point-min))
    (if (re-search-forward (concat "^\\*+ " (regexp-quote title) "$") nil t)
        (let ((line (buffer-substring (line-beginning-position) (line-end-position))))
          (cons (line-beginning-position) (org-roam-pi--count-stars line)))
      nil)))

(defun org-roam-pi--heading-db-title (headline)
  "Return HEADLINE's title the way Org-roam stores it in the database.
Org-roam keeps the plain title without the TODO keyword, priority, and
tags, with Org links in display format, so the stored title differs
from the raw heading line. Mirror `org-roam-db-insert-node-data'.
HEADLINE is an org-element headline object."
  (save-excursion
    (goto-char (org-element-property :begin headline))
    (org-link-display-format (nth 4 (org-heading-components)))))

(defun org-roam-pi--ensure-file-id-drawer (content)
  "Ensure CONTENT starts with a :PROPERTIES: drawer containing an :ID:.
Generate the ID when missing. Returns the new content string."
  (with-temp-buffer
    (insert (or content ""))
    (goto-char (point-min))
    (if (looking-at ":PROPERTIES:")
        (let ((has-id nil))
          (when (re-search-forward "^:END:" nil t)
            (let ((drawer-end (match-beginning 0)))
              (goto-char (point-min))
              (when (search-forward ":ID:" drawer-end t)
                (setq has-id t))))
          (unless has-id
            (goto-char (point-min))
            (when (re-search-forward "^:END:" nil t)
              (beginning-of-line)
              (insert (format ":ID:       %s\n" (org-roam-pi--generate-id))))))
      (insert (format ":PROPERTIES:\n:ID:       %s\n:END:\n" (org-roam-pi--generate-id))))
    (buffer-substring-no-properties (point-min) (point-max))))

(defun org-roam-pi--ensure-file-node-header (content title &optional author)
  "Ensure CONTENT starts with a file-level node header.
The header is a :PROPERTIES: drawer with an :ID: (generated when missing)
followed by a #+TITLE: line set to TITLE when missing. Add #+AUTHOR: AUTHOR
only when AUTHOR is non-nil and no #+AUTHOR: line exists.
Returns the new content string. Existing content follows the header."
  (let ((with-drawer (org-roam-pi--ensure-file-id-drawer content)))
    (if (string-match-p "\\(?:^\\|\\n\\)#\\+TITLE:" with-drawer)
        with-drawer
      (let ((pos (with-temp-buffer
                   (insert with-drawer)
                   (goto-char (point-min))
                   (re-search-forward "^:END:" nil t)
                   (line-end-position))))
        (concat (substring with-drawer 0 pos)
                (format "\n#+TITLE: %s\n" title)
                (if author (format "#+AUTHOR: %s\n" author) "")
                (substring with-drawer pos))))))

(defun org-roam-pi--check-content (content)
  "Signal an error when CONTENT has lines that are level-1 org headings.
A level-1 heading inside CONTENT escapes the heading it is inserted
under and breaks the file structure. Deeper subheadings (lines
starting with **) are allowed: note formats nest ** sections under
their parent heading. Returns nil when CONTENT is safe."
  (dolist (line (split-string (or content "") "\n"))
    (when (string-match-p "^\\*[ \t]" line)
      (error "content must not contain level-1 org headings (lines starting with \"* \")")))
  nil)

(defun org-roam-pi--save-file (content file)
  "Write CONTENT to FILE, encrypting when FILE ends in .gpg.
Returns t on success, or an error JSON string on gpg failure."
  (if (string-suffix-p ".gpg" file)
      (let ((result (org-roam-pi--encrypt-and-save content file org-roam-pi-gpg-encrypt-to)))
        (if (stringp result)
            (org-roam-pi--error result)
          t))
    (with-temp-buffer
      (insert content)
      (write-region (point-min) (point-max) file nil 'nomesg))
    t))


;;;###autoload
(defun org-roam-pi-sync-db ()
  "Synchronize the org-roam database with the notes on disk.
Returns a JSON string. This makes notes written or pulled since the
last sync visible to search and retrieve."
  (org-roam-pi--dbg "sync-db")
  (if (not (require 'org-roam nil t))
      (org-roam-pi--error "org-roam is not available in Emacs")
    (condition-case err
        (progn
          (let ((org-roam-directory org-roam-pi-directory))
            (org-roam-db-sync))
          (org-roam-pi--json '((status . "db-synced"))))
      (error
       (org-roam-pi--error (error-message-string err))))))

;;;###autoload
(defun org-roam-pi-search (query &optional max-results)
  "Search org-roam nodes by QUERY across titles, aliases, and properties.
MAX-RESULTS caps the output (default 10).
Returns a JSON string."
  (org-roam-pi--bootstrap)
  (org-roam-pi--dbg (format "search query=%s max=%s" query (or max-results 10)))
  (let* ((max (or max-results 10))
         (results '())
         (query-re (regexp-opt (list query) t))
         (db-available (org-roam-pi--db-available-p))
         (id-set (make-hash-table :test 'equal)))
    ;; Search DB by title and aliases if available
    (when db-available
      (dolist (nid (append
                    (mapcar #'car (org-roam-db-query [:select [id] :from nodes
                                                      :where (like title $s1)]
                                                     (concat "%" query "%")))
                    (mapcar #'car (org-roam-db-query [:select [node-id] :from aliases
                                                      :where (like alias $s1)]
                                                     (concat "%" query "%")))))
        (puthash nid t id-set)))
    ;; Also search cached nodes for properties match (DB stores properties as opaque plist string)
    (dolist (node (org-roam-pi--node-list))
      (when (< (length results) max)
        (let* ((nid (org-roam-pi--node-id node))
               (title (org-roam-pi--node-title node))
               (props (org-roam-pi--node-properties node))
               (aliases (org-roam-pi--node-aliases node))
               (matched (or (gethash nid id-set)
                            (string-match-p query-re title)
                            (seq-some (lambda (a) (string-match-p query-re a)) aliases)
                            (and props (string-match-p query-re (prin1-to-string props))))))
          (when matched
            (unless (gethash nid id-set)
              (puthash nid t id-set))
            (push (org-roam-pi--node-to-map node org-roam-pi-directory) results)))))
    (org-roam-pi--dbg (format "search found %d results" (length results)))
    (org-roam-pi--json (nreverse results))))

;;;###autoload
(defun org-roam-pi-retrieve (&optional node-id title)
  "Retrieve full content of a node by NODE-ID or TITLE.
Returns a JSON string with title, file, and content."
  (org-roam-pi--bootstrap)
  (org-roam-pi--dbg (format "retrieve id=%s title=%s" node-id title))
  (let ((id node-id)
        (node nil))
    ;; Resolve title -> id if needed
    (if (not id)
        (when title
          (setq node (org-roam-pi--node-from-title title))
          (when node (setq id (org-roam-pi--node-id node)))))
    ;; Find by id
    (if (not (and id node))
        (setq node (org-roam-pi--node-from-id id)))
    (if (not node)
        (org-roam-pi--error "Node not found")
      (let* ((file (org-roam-pi--node-file node))
             (level (org-roam-pi--node-level node))
             (full-content (org-roam-pi--read-file file))
             (content full-content))
        ;; For headline-level nodes, extract only the subtree
        (when (and full-content (> level 0))
          (org-roam-pi--with-org-buffer full-content
            (goto-char (point-min))
            (let ((start nil))
              ;; Locate the entry by ID with the Org function
              ;; `org-find-entry-with-id'. It understands planning lines
              ;; (SCHEDULED, DEADLINE, CLOSED), property order, TODO
              ;; keywords, priorities, tags, and inline links. Content starts
              ;; after the heading line, as before, so the title is not
              ;; duplicated in the body.
              (let ((pos (when id (org-find-entry-with-id id))))
                (when pos
                  (goto-char pos)
                  (end-of-line)
                  (setq start (point-marker))))
              ;; Fallback for nodes whose :ID: cannot be located: match the
              ;; heading title the way Org-roam stores it in the database. The
              ;; raw heading line keeps the TODO keyword, inline links, and
              ;; tags, while the stored title is the plain title with links in
              ;; display format, so compare against the normalized title.
              (unless start
                (let ((want-title (org-roam-pi--node-title node)))
                  (org-element-map (org-element-parse-buffer) 'headline
                    (lambda (hl)
                      (when (and (not start)
                                 (string= (org-roam-pi--heading-db-title hl) want-title))
                        (setq start (org-element-property :begin hl)))))
                  (when start (goto-char start))))
              (when start
                (org-end-of-subtree t t)
                (setq content (buffer-substring-no-properties start (point-marker)))))))
        (if content
            (let ((max-len 20000)
                  (truncated nil))
              (when (> (length content) max-len)
                (setq content (substring content 0 max-len)
                      truncated t))
              (org-roam-pi--json `((title . ,(org-roam-pi--node-title node))
                                    (file . ,file)
                                    (content . ,content)
                                    (truncated . ,truncated))))
          (org-roam-pi--error (format "Could not read file: %s" file)))))))

;;;###autoload
(defun org-roam-pi-links (&optional node-id title direction)
  "Show graph neighbors of a node.
DIRECTION is \"outgoing\", \"incoming\", or \"both\" (default).
Uses org-roam SQLite DB when available, falls back to file scanning.
Returns a JSON string."
  (org-roam-pi--bootstrap)
  (org-roam-pi--dbg (format "links id=%s title=%s dir=%s" node-id title direction))
  (let ((id node-id)
        (node nil))
    (if (not id)
        (when title
          (setq node (org-roam-pi--node-from-title title))
          (when node (setq id (org-roam-pi--node-id node)))))
    (if (not id)
        (org-roam-pi--error "Provide node_id or title")
      (if (not node)
          (setq node (org-roam-pi--node-from-id id)))
      (if (not node)
          (org-roam-pi--error "Node not found")
        (let* ((dir (or direction "both"))
               (outgoing '())
               (incoming '())
               (use-db (and (require 'org-roam-db nil t)
                            (fboundp 'org-roam-db-query))))
          (if use-db
              ;; DB path: query SQLite directly
              (let* ((db (ignore-errors (org-roam-db)))
                     (dest-ids '())
                     (src-ids '()))
                (when db
                  (when (or (string= dir "outgoing") (string= dir "both"))
                    (dolist (row (emacsql db [:select [dest] :from links :where (= source $s1)] id))
                      (push (car row) dest-ids)))
                  (when (or (string= dir "incoming") (string= dir "both"))
                    (dolist (row (emacsql db [:select [source] :from links :where (= dest $s1)] id))
                      (push (car row) src-ids))))
                (org-roam-pi--dbg (format "links from db: %d outgoing, %d incoming" (length dest-ids) (length src-ids)))
                (dolist (dest-id (seq-uniq (nreverse dest-ids)))
                  (let ((dest-node (org-roam-pi--node-from-id dest-id)))
                    (when dest-node
                      (push (org-roam-pi--node-to-map dest-node org-roam-pi-directory) outgoing))))
                (dolist (src-id (seq-uniq (nreverse src-ids)))
                  (let ((src-node (org-roam-pi--node-from-id src-id)))
                    (when src-node
                      (push (org-roam-pi--node-to-map src-node org-roam-pi-directory) incoming)))))
            ;; Fallback: file scanning cache
            (when (or (string= dir "outgoing") (string= dir "both"))
              (dolist (dest-id (org-roam-pi--node-outgoing id))
                (let ((dest-node (org-roam-pi--node-from-id dest-id)))
                  (when dest-node
                    (push (org-roam-pi--node-to-map dest-node org-roam-pi-directory) outgoing)))))
            (when (or (string= dir "incoming") (string= dir "both"))
              (dolist (src-id (org-roam-pi--node-incoming id))
                (let ((src-node (org-roam-pi--node-from-id src-id)))
                  (when src-node
                    (push (org-roam-pi--node-to-map src-node org-roam-pi-directory) incoming))))))
          (org-roam-pi--json `((title . ,(org-roam-pi--node-title node))
                                (id . ,id)
                                (outgoing . ,(nreverse outgoing))
                                (incoming . ,(nreverse incoming)))))))))
;;;###autoload
(defun org-roam-pi-graph (&optional node-id title max-hops)
  "Multi-hop BFS traversal from a seed node.
MAX-HOPS defaults to 2, maximum 3.
Returns a JSON string."
  (org-roam-pi--bootstrap)
  (let ((id node-id)
  (org-roam-pi--dbg (format "graph id=%s title=%s hops=%s" node-id title (or max-hops 2)))
        (node nil))
    (if (not id)
        (when title
          (setq node (org-roam-pi--node-from-title title))
          (when node (setq id (org-roam-pi--node-id node)))))
    (if (not id)
        (org-roam-pi--error "Provide node_id or title")
      (let* ((max-hops (min (or max-hops 2) 3))
             (visited (list id))
             (queue `(((id . ,id) (hop . 0))))
             (results '()))
        (while queue
          (let* ((current (car queue)))
            (setq queue (cdr queue))
            (let* ((cur-id (cdr (assoc 'id current)))
                   (cur-hop (cdr (assoc 'hop current)))
                   (cur-node (org-roam-pi--node-from-id cur-id)))
              (when cur-node
                (push `((title . ,(org-roam-pi--node-title cur-node))
                        (id . ,cur-id)
                        (hop . ,cur-hop))
                      results))
                ;; Get neighbors from DB or cache
                (when (< cur-hop max-hops)
                  (let* ((use-db (and (require 'org-roam-db nil t)
                                      (fboundp 'org-roam-db-query)))
                         (out-neighbors '())
                         (in-neighbors '()))
                    (if use-db
                        (let ((db (ignore-errors (org-roam-db))))
                          (when db
                            (dolist (row (emacsql db [:select [dest] :from links :where (= source $s1)] cur-id))
                              (push (car row) out-neighbors))
                            (dolist (row (emacsql db [:select [source] :from links :where (= dest $s1)] cur-id))
                              (push (car row) in-neighbors))))
                      (progn
                        (setq out-neighbors (org-roam-pi--node-outgoing cur-id))
                        (setq in-neighbors (org-roam-pi--node-incoming cur-id))))
                    (let* ((neighbors (seq-uniq (append out-neighbors in-neighbors))))
                      (dolist (nid neighbors)
                        (if (not (member nid visited))
                            (progn
                              (push nid visited)
                              (push `((id . ,nid) (hop . ,(1+ cur-hop))) queue))))))))))
        (org-roam-pi--json (nreverse results))))))

;;;###autoload
(defun org-roam-pi-create (title content &optional file refs)
  "Create a new note in org-roam.
TITLE is the node title, CONTENT is the body text.
FILE is an optional target path (auto-picked if omitted).
REFS is an optional list of reference strings stored as a ROAM_REFS
property.
Returns a JSON string."
  (org-roam-pi--bootstrap)
  (let* ((target-file file)
  (org-roam-pi--dbg (format "create title=%s" title))
         (roam-dir org-roam-pi-directory))
    ;; Auto-pick file if not specified
    (if (not target-file)
        (setq target-file (org-roam-pi--pick-file-for-title title)))
    (if (not target-file)
      (let ((safe-name (replace-regexp-in-string "[^a-z0-9]+" "-"
                                     (replace-regexp-in-string "^-\\|-$" ""
                                                               (downcase title)))))
        (setq target-file (expand-file-name (format "%s.org.gpg" safe-name) roam-dir))))

    ;; Ensure absolute path
    (if (not (file-name-absolute-p target-file))
        (setq target-file (expand-file-name target-file roam-dir)))

    (let* ((org-id (org-roam-pi--generate-id))
           (ref-line (when refs (format ":ROAM_REFS: %s\n" (mapconcat #'identity refs " "))))
           (file-exists (file-exists-p target-file))
           (existing-content (and file-exists
                                  (org-roam-pi--read-file target-file)))
           ;; New top-level file: file-level node header (ID drawer, title, author)
           (new-file-template
            (org-roam-pi--ensure-file-node-header content title org-roam-pi-author))
           ;; Append to existing file: top-level headline with its own ID
           (new-note-headline
            (format "* %s\n:PROPERTIES:\n:ID:       %s\n%s:END:\n\n%s\n"
                    title org-id (or ref-line "") content))
           (combined (if file-exists
                         (concat existing-content "\n" new-note-headline "\n")
                       new-file-template)))
      ;; Encrypt and save if .gpg
      (if (string-suffix-p ".gpg" target-file)
            (let ((result (org-roam-pi--encrypt-and-save combined target-file org-roam-pi-gpg-encrypt-to)))
              (if (stringp result)
                  (org-roam-pi--error result)
                (org-roam-pi--json `((status . "created")
                                      (title . ,title)
                                      (id . ,org-id)
                                      (file . ,(file-relative-name target-file roam-dir))))))
          ;; Plain text save
          (with-temp-buffer
            (insert combined)
            (write-region (point-min) (point-max) target-file nil 'nomesg))
        (org-roam-pi--json `((status . "created")
                              (title . ,title)
                              (id . ,org-id)
                              (file . ,(file-relative-name target-file roam-dir))))))))

;;;###autoload
(defun org-roam-pi-append-journal (title content &optional date)
  "Append a journal entry titled TITLE with body CONTENT for DATE.
DATE is YYYY-MM-DD and defaults to today. The journal file gets a
file-level :ID: and a * DATE level-1 title when missing, and the entry
is appended as a ** HH:MM TITLE level-2 section at the end of the file.
Returns a JSON string."
  (org-roam-pi--bootstrap)
  (org-roam-pi--dbg (format "append-journal title=%s date=%s" title (or date "today")))
  (org-roam-pi--check-content content)
  (let* ((date-str (or date (format-time-string "%Y-%m-%d")))
         (_ (unless (string-match-p "^[0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\}$" date-str)
              (error "date must be YYYY-MM-DD: %s" date-str)))
         (journal-dir (expand-file-name org-roam-pi-journal-directory org-roam-pi-directory))
         (target-file (expand-file-name (format "%s.org.gpg" date-str) journal-dir))
         (timestamp (format-time-string "%H:%M"))
         (entry (format "** %s %s\n%s\n" timestamp title content))
         (existing (org-roam-pi--read-file target-file))
         (combined nil))
    (if (not (file-directory-p journal-dir))
        (make-directory journal-dir t))
    (if (not (file-exists-p target-file))
        (setq combined (concat (org-roam-pi--ensure-file-id-drawer "")
                               (format "* %s\n\n" date-str)
                               entry "\n"))
      (let* ((body (or existing ""))
             (with-title (cond
                           ((string-match "^\\* [^\n]*$" body)
                            body)
                           ((string-match "^:PROPERTIES:\n.*^:END:\n" body)
                            (let ((pos (match-end 0)))
                              (concat (substring body 0 pos)
                                      (format "* %s\n\n" date-str)
                                      (substring body pos))))
                           (t
                            (concat (format "* %s\n\n" date-str) body))))
             (with-header (org-roam-pi--ensure-file-id-drawer with-title)))
        (setq combined (concat with-header
                               (if (string-suffix-p "\n" with-header) "" "\n")
                               entry "\n"))))
    (let ((ok (org-roam-pi--save-file combined target-file)))
      (if (not ok)
          ok
        (org-roam-pi--json `((status . "appended")
                              (date . ,date-str)
                              (title . ,title)
                              (file . ,(file-relative-name target-file org-roam-pi-directory))))))))

;;;###autoload
(defun org-roam-pi-add-child (target parent-title child-title content &optional refs)
  "Insert a new heading titled CHILD-TITLE under an existing heading.
TARGET is a node ID or a file path (relative to the roam directory).
PARENT-TITLE is the exact headline title to nest under. Use \"\" to add
a top-level heading at the end of the file. The new heading gets its own
ID and the level below the parent. REFS is an optional list of reference
strings stored as a ROAM_REFS property.
Returns a JSON string."
  (org-roam-pi--bootstrap)
  (org-roam-pi--dbg (format "add-child target=%s parent=%s child=%s" target parent-title child-title))
  (org-roam-pi--check-content content)
  (let* ((file (org-roam-pi--resolve-target-file target))
         (full-content (org-roam-pi--read-file file)))
    (if (or (not full-content) (string-empty-p full-content))
        (org-roam-pi--error (format "Could not read file (empty or unreadable): %s" file))
      (let ((org-id (org-roam-pi--generate-id))
            (ref-line (when refs (format ":ROAM_REFS: %s\n" (mapconcat #'identity refs " ")))))
        (let ((new-content
               (org-roam-pi--with-org-buffer full-content
                 (if (string= parent-title "")
                     (progn
                       (goto-char (point-max))
                       (unless (eolp) (insert "\n"))
                       (insert (concat "* " child-title "\n"
                                       ":PROPERTIES:\n:ID:       " org-id "\n"
                                       (or ref-line "")
                                       ":END:\n\n" content "\n")))
                   (let ((parent (org-roam-pi--find-heading parent-title)))
                     (if (not parent)
                         (error "Parent heading not found: %s" parent-title)
                       (goto-char (car parent))
                       (org-end-of-subtree t t)
                       (insert (concat "\n"
                                       (make-string (1+ (cdr parent)) ?\*)
                                       " " child-title "\n"
                                       ":PROPERTIES:\n:ID:       " org-id "\n"
                                       (or ref-line "")
                                       ":END:\n\n" content "\n")))))
                 (buffer-substring-no-properties (point-min) (point-max)))))
          (let ((ok (org-roam-pi--save-file new-content file)))
            (cond
             ((eq ok t)
              (org-roam-pi--json `((status . "added")
                                    (title . ,child-title)
                                    (id . ,org-id)
                                    (file . ,(file-relative-name file org-roam-pi-directory)))))
             ((stringp ok) ok)
             (t (org-roam-pi--error (format "save-file returned %S for %s" ok file))))))))))

(defun org-roam-pi--count-stars (line)
  "Return the number of leading * characters in LINE."
  (let ((n 0) (i 0) (l (length line)))
    (while (and (< i l) (= (aref line i) ?\*))
      (setq n (1+ n)) (setq i (1+ i)))
    n))

;;;###autoload
(defun org-roam-pi-edit-entry (target title content)
  "Replace the body of an existing heading titled TITLE in the file of TARGET.
TARGET is a node ID or a file path (relative to the roam directory).
The heading line, its property drawer and its ID stay unchanged. Only the
direct body is replaced; subheadings of TITLE are preserved.
Returns a JSON string."
  (org-roam-pi--bootstrap)
  (org-roam-pi--dbg (format "edit-entry target=%s title=%s" target title))
  (org-roam-pi--check-content content)
  (let* ((file (org-roam-pi--resolve-target-file target))
         (full-content (org-roam-pi--read-file file)))
    (if (not full-content)
        (org-roam-pi--error (format "Could not read file: %s" file))
      (org-roam-pi--with-org-buffer full-content
        (let ((heading (org-roam-pi--find-heading title)))
          (if (not heading)
              (error "Entry not found: %s" title)
            (goto-char (car heading))
            (forward-line 1)
            (let ((body-start (point)))
              (when (looking-at ":PROPERTIES:")
                (when (re-search-forward "^:END:" nil t)
                  (forward-line 1)
                  (setq body-start (point))))
              (let ((body-end (point-max)))
                (while (re-search-forward "^\\*+" (point-max) t)
                  (setq body-end (line-beginning-position))
                  (goto-char (point-max)))
                (delete-region body-start body-end)
                (goto-char body-start)
                (insert (concat "\n"
                                (if (string-suffix-p "\n" content)
                                    (substring content 0 (1- (length content)))
                                  content)
                                "\n"))
                (let ((new-content (buffer-substring-no-properties (point-min) (point-max))))
                  (let ((ok (org-roam-pi--save-file new-content file)))
                    (if (not ok)
                        ok
                      (org-roam-pi--json `((status . "edited")
                                            (title . ,title)
                                            (file . ,(file-relative-name file org-roam-pi-directory)))))))))))))))

;;;###autoload
(defun org-roam-pi-rename (target title new-title)
  "Rename the heading titled TITLE to NEW-TITLE in the file of TARGET.
TARGET is a node ID or a file path (relative to the roam directory).
The heading level, its property drawer and its ID stay unchanged. NEW-TITLE
must be a single non-empty line. Returns a JSON string."
  (org-roam-pi--bootstrap)
  (org-roam-pi--dbg (format "rename target=%s title=%s new-title=%s" target title new-title))
  (when (or (string-empty-p new-title) (string-match-p "[\n\r]" new-title))
    (error "new title must be a single non-empty line"))
  (let* ((file (org-roam-pi--resolve-target-file target))
         (full-content (org-roam-pi--read-file file)))
    (if (not full-content)
        (org-roam-pi--error (format "Could not read file: %s" file))
      (org-roam-pi--with-org-buffer full-content
        (let ((heading (org-roam-pi--find-heading title)))
          (if (not heading)
              (error "Entry not found: %s" title)
            (goto-char (car heading))
            (org-edit-headline new-title)
            (let ((new-content (buffer-substring-no-properties (point-min) (point-max))))
              (let ((ok (org-roam-pi--save-file new-content file)))
                (if (not ok)
                    ok
                  (org-roam-pi--json `((status . "renamed")
                                        (title . ,new-title)
                                        (file . ,(file-relative-name file org-roam-pi-directory)))))))))))))

;;;###autoload
(defun org-roam-pi-set-aliases (target title aliases)
  "Set the ROAM_ALIASES property of the heading titled TITLE.
TARGET is a node ID or a file path (relative to the roam directory).
ALIASES is a comma-separated string; an empty string removes the property.
Returns a JSON string."
  (org-roam-pi--bootstrap)
  (org-roam-pi--dbg (format "set-aliases target=%s title=%s aliases=%s" target title aliases))
  (let ((names (seq-remove #'string-empty-p
                           (mapcar #'string-trim (split-string (or aliases "") "," t)))))
    (let* ((file (org-roam-pi--resolve-target-file target))
           (full-content (org-roam-pi--read-file file)))
      (if (not full-content)
          (org-roam-pi--error (format "Could not read file: %s" file))
        (org-roam-pi--with-org-buffer full-content
          (let ((heading (org-roam-pi--find-heading title)))
            (if (not heading)
                (error "Entry not found: %s" title)
              (goto-char (car heading))
              (if names
                  ;; org-roam reads the value with `split-string-and-unquote':
                  ;; aliases are space-separated and quoted when they hold a space
                  (org-set-property "ROAM_ALIASES" (mapconcat (lambda (a) (format "%S" a)) names " "))
                (org-delete-property "ROAM_ALIASES"))
              (let ((new-content (buffer-substring-no-properties (point-min) (point-max))))
                (let ((ok (org-roam-pi--save-file new-content file)))
                  (if (not ok)
                      ok
                    (org-roam-pi--json `((status . "aliases-set")
                                          (title . ,title)
                                          (aliases . ,names)
                                          (file . ,(file-relative-name file org-roam-pi-directory))))))))))))))

(defun org-roam-pi--build-entry-neighborhood ()
  "Build entry node neighborhood section.
Returns a string of markdown text."
  (let* ((capped-nodes (seq-take org-roam-pi-entry-nodes org-roam-pi-entry-node-cap))
         (all-nodes (org-roam-pi--node-list))
         (sections '()))
    (dolist (entry-title capped-nodes)
      (let ((entry-node (org-roam-pi--node-from-title entry-title)))
        (when entry-node
          (let ((lines (list (format "## %s" entry-title))))
            ;; Properties (only show if non-empty after filtering)
            (let* ((props (org-roam-pi--node-properties entry-node))
                   (filtered '()))
              (when props
                (dolist (key (mapcar #'car props))
                  (when-let* ((val (cdr (assoc key props)))
                              ((not (member key '("ID" "FILE" "BLOCKED")))))
                    (push (format "  - %s: %s" key val) filtered))))
              (when filtered
                (push "Properties:" lines)
                (dolist (p (nreverse filtered))
                  (push p lines))))
            ;; Body text (first-level paragraphs and bullet points)
            (when-let* ((body-text (org-roam-pi--extract-node-body entry-node 500)))
              (dolist (line (split-string body-text "\n"))
                (when (string-trim line)
                  (push (format "  %s" line) lines))))
            ;; Connected nodes from DB or cache
            (let* ((entry-id (org-roam-pi--node-id entry-node))
                   (use-db (and (require 'org-roam-db nil t)
                                (fboundp 'org-roam-db-query)))
                   (outgoing-ids '())
                   (linked-nodes '()))
              (if use-db
                  (let ((db (ignore-errors (org-roam-db))))
                    (when db
                      (dolist (row (emacsql db [:select [dest] :from links :where (= source $s1)] entry-id))
                        (push (car row) outgoing-ids))))
                (setq outgoing-ids (org-roam-pi--node-outgoing entry-id)))
              (dolist (dest-id (seq-uniq (nreverse outgoing-ids)))
                (let ((dest-node (org-roam-pi--node-from-id dest-id)))
                  (when dest-node
                    (push (format "- -> %s" (org-roam-pi--node-title dest-node))
                          linked-nodes))))
              (when linked-nodes
                (push "Connected nodes:" lines)
                (dolist (ln (seq-take (nreverse linked-nodes) 20))
                  (push ln lines))))
            ;; Append this entry's section
            (push (mapconcat #'identity (nreverse lines) "\n") sections)))))
    (mapconcat #'identity sections "\n\n")))

(defun org-roam-pi--build-open-todos ()
  "Build open TODO section.
Returns a string of markdown text."
  (if (not org-roam-pi-include-open-todos)
      ""
    (let* ((all-nodes (org-roam-pi--node-list))
           (todos '()))
      ;; Collect open todos
      (dolist (node all-nodes)
        (let* ((todo (org-roam-pi--node-todo node))
               (priority (org-roam-pi--node-priority node)))
          (when (and todo
                     (not (member todo '("DONE" "" nil)))
                     (stringp todo))
            (push `((todo . ,todo)
                    (title . ,(org-roam-pi--node-title node))
                    (priority . ,(or priority ""))
                    (file . ,(file-relative-name (org-roam-pi--node-file node) org-roam-pi-directory)))
                  todos))))
      ;; Sort by todo keyword priority
      (setq todos (seq-sort (lambda (a b)
                              (let* ((ta (cdr (assoc 'todo a)))
                                     (tb (cdr (assoc 'todo b)))
                                     (ra (pcase ta
                                           ("WAITING" 1) ("NEXT" 2) ("TODO" 3) (_ 4)))
                                     (rb (pcase tb
                                           ("WAITING" 1) ("NEXT" 2) ("TODO" 3) (_ 4))))
                                (< ra rb)))
                            todos))
      ;; Format output
      (when todos
        (let ((lines '("## Open TODOs")))
          (dolist (t (seq-take todos 30))
            (let* ((todo (cdr (assoc 'todo t)))
                   (title (cdr (assoc 'title t)))
                   (pri (cdr (assoc 'priority t)))
                   (file (cdr (assoc 'file t))))
              (push (format "- [%s] %s%s (%s)" todo title
                            (if (not (string= pri "")) (format " [#%s]" pri) "")
                            file)
                    lines)))
          (mapconcat #'identity (nreverse lines) "\n"))))))

(defun org-roam-pi--extract-journal-date (file-path)
  "Extract YYYY-MM-DD from a journal FILE-PATH, or nil."
  (let ((match (string-match "/journal/\\([0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\}\\)" file-path)))
    (when match
      (substring file-path (match-beginning 1) (match-end 1)))))

(defun org-roam-pi--build-journal-entries ()
  "Build journal entries section.
Returns a string of markdown text."
  (let* ((all-nodes (org-roam-pi--node-list))
         (journal-nodes (seq-filter (lambda (n)
                                      (and (= (org-roam-pi--node-level n) 0)
                                           (string-match-p "/journal/" (org-roam-pi--node-file n))))
                                    all-nodes))
         (today (current-time))
         (recent-cutoff (time-add today (days-to-time (* -1 org-roam-pi-journal-recent-days))))
         (titles-only-cutoff (time-add today (days-to-time (* -1 org-roam-pi-journal-titles-only-days))))
         (sections '()))
    ;; Sort by title descending
    (setq journal-nodes (seq-sort (lambda (a b)
                                    (string< (org-roam-pi--node-title b)
                                              (org-roam-pi--node-title a)))
                                  journal-nodes))
    (dolist (node journal-nodes)
      (let* ((file (org-roam-pi--node-file node))
             (date-str (org-roam-pi--extract-journal-date file)))
        (when date-str
          (let* ((year (string-to-number (substring date-str 0 4)))
                 (month (string-to-number (substring date-str 5 7)))
                 (day (string-to-number (substring date-str 8 10)))
                 (entry-time (encode-time 0 0 12 day month year)))
            ;; Skip if older than titles-only cutoff
            (if (not (time-less-p entry-time titles-only-cutoff))
              (if (time-less-p recent-cutoff entry-time)
                  ;; Recent: decrypt and show content
                  (let* ((content (org-roam-pi--read-file file))
                         (lines (list (format "### %s" date-str))))
                    (when content
                      (let ((paragraphs (seq-filter (lambda (p)
                                                      (and (not (string-prefix-p "#+" p))
                                                           (string-trim p)))
                                                    (split-string content "\n\n"))))
                        (dolist (p (seq-take paragraphs 3))
                          (push (substring (string-trim p) 0 200) lines))))
                    (push (mapconcat #'identity (nreverse lines) "\n") sections))
                ;; Older: child headlines only — parse file for sub-headlines
                (let* ((children (seq-filter (lambda (n)
                                               (and (> (org-roam-pi--node-level n) 0)
                                                    (string= (org-roam-pi--node-file n) file)))
                                             all-nodes))
                       (lines (list (format "#### %s" date-str))))
                  (dolist (child (seq-take children 10))
                    (push (format "- %s" (org-roam-pi--node-title child)) lines))
                  (push (mapconcat #'identity (nreverse lines) "\n") sections))))))
    (mapconcat #'identity (nreverse sections) "\n")))))

(defun org-roam-pi--build-recent-modifications ()
  "Build recently modified files section using DB or filesystem timestamps.
Returns a string of markdown text."
  (let* ((one-day-ago (- (float-time) (* 24 60 60)))
         (recent '())
         (lines '("## Recently Modified"))
         (db-available (org-roam-pi--db-available-p)))
    ;; Try DB first for mtime lookups
    (if db-available
        (dolist (row (org-roam-db-query [:select [file mtime] :from files]))
          (let ((mtime (float-time (nth 1 row))))
            (when (> mtime one-day-ago)
              (push `((file . ,(nth 0 row)) (mtime . ,mtime)) recent))))
      ;; Fallback to filesystem
      (dolist (f (org-roam-pi--all-org-files))
        (let* ((attrs (file-attributes f))
               (mtime (float-time (file-attribute-modification-time attrs))))
          (when (> mtime one-day-ago)
            (push `((file . ,f) (mtime . ,mtime)) recent)))))
    ;; Sort by mtime descending
    (setq recent (seq-sort (lambda (a b)
                             (> (cdr (assoc 'mtime a))
                                (cdr (assoc 'mtime b))))
                           recent))
    (dolist (f (seq-take recent 10))
      (let* ((file-path (cdr (assoc 'file f)))
             (mtime (cdr (assoc 'mtime f)))
             (short-file (file-relative-name file-path org-roam-pi-directory))
             (time-str (format-time-string "%Y-%m-%d %H:%M" mtime)))
        (push (format "- %s (%s)" short-file time-str) lines)))
    (when (> (length lines) 1)
      (mapconcat #'identity (nreverse lines) "\n"))))

(defun org-roam-pi--truncate-middle (text max-chars)
  "Truncate TEXT to MAX-CHARS by cutting the middle."
  (if (<= (length text) max-chars)
      text
    (let ((half (/ (- max-chars 6) 2)))
      (concat (substring text 0 half)
              "\n...\n"
              (substring text (- (length text) half))))))

;;;###autoload
(defun org-roam-pi-memory-context ()
  "Build the full ambient memory context from org-roam.
Returns a JSON string with the assembled markdown context."
  (org-roam-pi--bootstrap)
  (org-roam-pi--dbg "memory-context building...")
  (let* ((builders '(("entry" . org-roam-pi--build-entry-neighborhood)
                     ("todos" . org-roam-pi--build-open-todos)
                     ("journal" . org-roam-pi--build-journal-entries)
                     ("recent" . org-roam-pi--build-recent-modifications)))
         (budgets '(("entry" . 2000)
                    ("todos" . 2000)
                    ("journal" . 3000)
                    ("recent" . 1000)))
         (total-budget org-roam-pi-ambient-cap-chars)
         (results '())
         (used-chars 0))
    (dolist (sec builders)
      (let* ((name (car sec))
             (fn-name (cdr sec))
             (budget (cdr (assoc name budgets)))
             (text (funcall fn-name)))
        (when text
          (let ((effective-budget (min budget (- total-budget used-chars))))
            (when (> effective-budget 0)
              (let ((truncated nil))
                (when (> (length text) effective-budget)
                  (setq text (org-roam-pi--truncate-middle text effective-budget)
                        truncated t))
                (push `((text . ,text) (truncated . ,truncated)) results)
                (cl-incf used-chars (length text))))))))
    (let ((final-text (mapconcat (lambda (r)
                                   (let ((txt (cdr (assoc 'text r)))
                                         (trunc (cdr (assoc 'truncated r))))
                                     (if trunc
                                         (concat txt "\n<!-- truncated -->")
                                       txt)))
                                 (nreverse results)
                                 "\n\n")))
      (org-roam-pi--dbg (format "memory-context done (%d chars)" (length final-text)))
      (with-temp-buffer
        (insert final-text)
        (write-region (point-min) (point-max) org-roam-pi--context-log t))
      (org-roam-pi--json `((context . ,final-text)
                            (chars . ,(length final-text)))))))

;;;###autoload
(defun org-roam-pi-list-nodes (&optional max-nodes)
  "List all org-roam nodes as JSON.
MAX-NODES caps the output (default 100).
Returns a JSON string."
  (org-roam-pi--bootstrap)
  (org-roam-pi--dbg (format "list-nodes max=%s" (or max-nodes 100)))
  (let* ((max (or max-nodes 100))
         (results '()))
    (dolist (node (seq-take (org-roam-pi--node-list) max))
      (push (org-roam-pi--node-to-map node org-roam-pi-directory) results))
    (org-roam-pi--json (nreverse results))))

(provide 'org-roam-pi-memory)
;;; org-roam-pi-memory.el ends here
