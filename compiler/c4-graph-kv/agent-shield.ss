;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Single-Source Coding Agent C4 Compaction & Dynamic-Header Shield
;;; (`compiler/c4-graph-kv/agent-shield.ss`):
;;;   Canonicalizes standard OpenAI `/v1/chat/completions` `messages` + `tools`
;;;   into 4 immutable-first C4 strata without requiring proprietary client APIs:
;;;     - Stratum 0: Static primary `system` instructions + name-sorted `tools`
;;;     - Stratum 1: Pinned repository / `cache_control: ephemeral` / cartridge docs
;;;     - Stratum 2: Stable pre-compaction conversation turns
;;;     - Stratum 3: Relocated volatile blocks (`<env>`, `<git_status>`,
;;;                  `<system-reminder>`, timestamps, billing headers), late
;;;                  `system`/`developer` injections, compacted summaries, and
;;;                  the active user turn
;;;
;;;   Eliminates prefix-cache collapse under Coding Agent Context Compaction,
;;;   per-turn dynamic header churn, and nondeterministic MCP tool ordering,
;;;   while feeding Kontinuum's Single-Flight Global Spine COW sharing and
;;;   Tier-3 Merkle Disk KV-Cartridges directly.
;;;
;;;   Imports ONLY `:tao3k/kontinuum/compiler/c4-graph-kv/core` (zero FFI,
;;;   zero `:std/net`, zero `:clan/poo`, strictly zero `Any` / `:t` types).

(import :tao3k/kontinuum/compiler/c4-graph-kv/core)

(export (struct-out shield-plan)
        agent-shield-active-for-obj?
        agent-shield-option-bool
        agent-shield-canonicalize-tools
        agent-shield-partition-text
        agent-shield-partition-content
        agent-shield-compaction-text?
        agent-shield-stratify-messages
        agent-shield-render-stratified
        agent-shield-build-receipt
        agent-shield-compile-chat)

;; ============================================================================
;; 1. Pure String & JSON Helpers (Zero External Dependencies)
;; ============================================================================

(def (%hget obj (key : :string))
  (if (and (hash-table? obj) (hash-key? obj key))
    (let ((v (hash-ref obj key)))
      (if (void? v) #f v))
    #f))

(def (%char-ascii-lower (c : :char))
  => :char
  (let ((n (char->integer c)))
    (if (and (fx>= n 65) (fx<= n 90))
      (integer->char (fx+ n 32))
      c)))

(def (%string-downcase-ascii (s : :string))
  => :string
  (let* ((n (string-length s))
         (out (make-string n)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (string-set! out i (%char-ascii-lower (string-ref s i)))
        (lp (fx+ i 1))))
    out))

(def (%string-find-from (hay : :string) (needle : :string) (start : :fixnum))
  => :fixnum
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
     ((fx= nlen 0) start)
     ((fx> (fx+ start nlen) hlen) -1)
     (else
      (let ((lim (fx- hlen nlen)))
        (let outer ((i start :- :fixnum))
          => :fixnum
          (if (fx> i lim)
            -1
            (let inner ((j 0 :- :fixnum))
              => :fixnum
              (cond
               ((fx= j nlen) i)
               ((char=? (string-ref hay (fx+ i j)) (string-ref needle j))
                (inner (fx+ j 1)))
               (else (outer (fx+ i 1))))))))))))

(def (%string-prefix-ci? (s : :string) (pref-lower : :string))
  => :boolean
  (let ((slen (string-length s))
        (plen (string-length pref-lower)))
    (and (fx>= slen plen)
         (let lp ((i 0 :- :fixnum))
           => :boolean
           (cond
            ((fx= i plen) #t)
            ((char=? (%char-ascii-lower (string-ref s i)) (string-ref pref-lower i))
             (lp (fx+ i 1)))
            (else #f))))))

(def (%string-trim-spaces (s : :string))
  => :string
  (let ((n (string-length s)))
    (let* ((lo (let lp ((i 0 :- :fixnum))
                 => :fixnum
                 (if (and (fx< i n)
                          (let ((c (string-ref s i)))
                            (or (char=? c #\space) (char=? c #\tab)
                                (char=? c #\return) (char=? c #\newline))))
                   (lp (fx+ i 1))
                   i)))
           (hi (let lp ((j n :- :fixnum))
                 => :fixnum
                 (if (and (fx> j lo)
                          (let ((c (string-ref s (fx- j 1))))
                            (or (char=? c #\space) (char=? c #\tab)
                                (char=? c #\return) (char=? c #\newline))))
                   (lp (fx- j 1))
                   j))))
      (if (and (fx= lo 0) (fx= hi n))
        s
        (substring s lo hi)))))

(def (%string-split-lines (s : :string))
  => :list
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum) (start 0 :- :fixnum) (acc '() :- :list))
      => :list
      (cond
       ((fx>= i n)
        (reverse (cons (substring s start n) acc)))
       ((char=? (string-ref s i) #\newline)
        (lp (fx+ i 1) (fx+ i 1) (cons (substring s start i) acc)))
       (else
        (lp (fx+ i 1) start acc))))))

(def (%join-strings (xs : :list) (sep : :string))
  => :string
  (if (null? xs)
    ""
    (:- (call-with-output-string
          (lambda (p)
            (display (car xs) p)
            (let lp ((rest (cdr xs) :- :list))
              (when (pair? rest)
                (display sep p)
                (display (car rest) p)
                (lp (cdr rest))))))
        :string)))

;; ============================================================================
;; 2. Activation Detection & Canonical Tool Ordering
;; ============================================================================

(def (%content-has-shield-hints? content)
  => :boolean
  (and (list? content)
       (let lp ((ps content))
         => :boolean
         (if (null? ps)
           #f
           (let ((p (car ps)))
             (if (and (hash-table? p)
                      (or (eq? (%hget p "volatile") #t)
                          (hash-table? (%hget p "cache_control"))))
               #t
               (lp (cdr ps))))))))

(def (%messages-have-shield-hints? msgs)
  => :boolean
  (and (list? msgs)
       (let lp ((xs msgs))
         => :boolean
         (if (null? xs)
           #f
           (let ((m (car xs)))
             (if (and (hash-table? m)
                      (or (hash-table? (%hget m "cache_control"))
                          (eq? (%hget m "volatile") #t)
                          (eq? (%hget m "compacted") #t)
                          (fixnum? (%hget m "stratum"))
                          (%content-has-shield-hints? (%hget m "content"))))
               #t
               (lp (cdr xs))))))))

(def (agent-shield-option-bool obj (key : :string) (default-val : :boolean))
  => :boolean
  (let ((as (%hget obj "agent_shield")))
    (if (and (hash-table? as) (hash-key? as key) (boolean? (hash-ref as key)))
      (hash-ref as key)
      default-val)))

(def (agent-shield-active-for-obj? obj (env-default? : :boolean := #f))
  => :boolean
  (if (not (hash-table? obj))
    #f
    (let ((explicit-flag (and (hash-key? obj "c4_shield") (hash-ref obj "c4_shield")))
          (as-obj (%hget obj "agent_shield"))
          (cart-obj (%hget obj "kv_cartridge"))
          (msgs (%hget obj "messages")))
      (cond
       ((boolean? explicit-flag) explicit-flag)
       ((and (hash-table? as-obj) (hash-key? as-obj "enabled")
             (boolean? (hash-ref as-obj "enabled")))
        (hash-ref as-obj "enabled"))
       ((hash-table? as-obj) #t)
       ((hash-table? cart-obj) #t)
       ((%messages-have-shield-hints? msgs) #t)
       (else env-default?)))))

(def (%tool-entry-name t)
  => :string
  (if (not (hash-table? t))
    ""
    (let* ((fn (or (%hget t "function") t))
           (nm (and (hash-table? fn) (%hget fn "name"))))
      (if (string? nm) nm ""))))

;; Stably sort an OpenAI `tools` list by `function.name` so MCP/client JSON array
;; permutation NEVER invalidates Stratum-0 prefix KV or Byte-DFA cache keys.
;; Returns `(values sorted-tools reordered?)`.
(def (agent-shield-canonicalize-tools tools-raw)
  (if (or (not (list? tools-raw)) (null? tools-raw) (null? (cdr tools-raw)))
    (values tools-raw #f)
    (let* ((sorted (c4-stable-sort
                     tools-raw
                     (lambda (a b)
                       (string<? (%tool-entry-name a) (%tool-entry-name b)))))
           (reordered?
            (let lp ((xs tools-raw :- :list) (ys sorted :- :list))
              => :boolean
              (cond
               ((or (null? xs) (null? ys)) #f)
               ((not (string=? (%tool-entry-name (car xs)) (%tool-entry-name (car ys)))) #t)
               (else (lp (cdr xs) (cdr ys)))))))
      (values sorted reordered?))))

;; ============================================================================
;; 3. Volatile Block & Compaction Detection
;; ============================================================================

(def +volatile-xml-tags+
  '("env"
    "git_status"
    "system-reminder"
    "current_time"
    "timestamp"
    "volatile"
    "dynamic_context"))

(def +volatile-line-prefixes+
  '("x-anthropic-billing-header:"
    "current_date:"
    "current_time:"
    "timestamp:"
    "request_id:"
    "session_ts:"
    "git_branch:"
    "git_commit:"
    "cwd:"))

(def +compaction-markers+
  '("<summary>"
    "</summary>"
    "<context_summary>"
    "<compacted_context>"
    "[conversation summary]"
    "conversation summary:"
    "the following is a summary of the conversation history"))

(def (agent-shield-compaction-text? (s : :string))
  => :boolean
  (if (fx= (string-length s) 0)
    #f
    (let ((low (%string-downcase-ascii s)))
      (let lp ((ms +compaction-markers+ :- :list))
        => :boolean
        (cond
         ((null? ms) #f)
         ((fx>= (%string-find-from low (car ms) 0) 0) #t)
         (else (lp (cdr ms))))))))

(def (%find-earliest-volatile-tag (low : :string) (pos : :fixnum))
  ;; Returns `(values tag-idx close-end-idx)` or `(values -1 -1)`.
  (let ((best-start -1)
        (best-end -1))
    (for-each
      (lambda ((tag :- :string))
        (let* ((open-tok (string-append "<" tag ">"))
               (close-tok (string-append "</" tag ">"))
               (s-idx (%string-find-from low open-tok pos)))
          (when (and (fx>= s-idx 0)
                     (or (fx< best-start 0) (fx< s-idx best-start)))
            (let ((e-idx (%string-find-from low close-tok (fx+ s-idx (string-length open-tok)))))
              (when (fx>= e-idx 0)
                (set! best-start s-idx)
                (set! best-end (fx+ e-idx (string-length close-tok))))))))
      +volatile-xml-tags+)
    (values best-start best-end)))

(def (%volatile-header-line? (line : :string))
  => :boolean
  (let ((trimmed (%string-trim-spaces line)))
    (and (fx> (string-length trimmed) 0)
         (let lp ((ps +volatile-line-prefixes+ :- :list))
           => :boolean
           (cond
            ((null? ps) #f)
            ((%string-prefix-ci? trimmed (car ps)) #t)
            (else (lp (cdr ps))))))))

;; Partition `text` into `(values static-text volatile-blocks-list)`.
;; Strips XML-tagged volatile blocks (`<env>...</env>`, `<git_status>...</git_status>`,
;; `<system-reminder>...</system-reminder>`, etc.) and volatile single-line headers
;; (`x-anthropic-billing-header:`, `current_date:`, `cwd:`, etc.) while keeping
;; non-volatile prose intact.
(def (agent-shield-partition-text (text : :string))
  (let* ((n (string-length text))
         (low (%string-downcase-ascii text))
         (static-chunks '())
         (vol-blocks '()))
    ;; Pass 1: extract tagged XML volatile blocks in order.
    (let lp ((pos 0 :- :fixnum))
      (when (fx< pos n)
        (let-values (((t-start t-end) (%find-earliest-volatile-tag low pos)))
          (if (fx< t-start 0)
            (set! static-chunks (cons (substring text pos n) static-chunks))
            (begin
              (when (fx> t-start pos)
                (set! static-chunks (cons (substring text pos t-start) static-chunks)))
              (set! vol-blocks (cons (%string-trim-spaces (substring text t-start t-end)) vol-blocks))
              (lp t-end))))))
    ;; Pass 2: filter single-line volatile header lines from the remaining static text.
    (let* ((after-xml (apply string-append (reverse static-chunks)))
           (lines (%string-split-lines after-xml))
           (keep-lines '())
           (line-vols '()))
      (for-each
        (lambda ((ln :- :string))
          (if (%volatile-header-line? ln)
            (set! line-vols (cons (%string-trim-spaces ln) line-vols))
            (set! keep-lines (cons ln keep-lines))))
        lines)
      (let* ((all-vols (append (reverse vol-blocks) (reverse line-vols)))
             (static-out (if (null? all-vols)
                           text
                           (%string-trim-spaces (%join-strings (reverse keep-lines) "\n")))))
        (values static-out all-vols)))))

;; Partition either a string or an OpenAI/Anthropic structured content array.
;; Returns `(values static-text pinned-text volatile-blocks-list)`.
(def (agent-shield-partition-content content (relocate-volatile? : :boolean := #t))
  (cond
   ((string? content)
    (if relocate-volatile?
      (let-values (((st vols) (agent-shield-partition-text content)))
        (values st "" vols))
      (values content "" '())))
   ((list? content)
    (let ((st-parts '())
          (pin-parts '())
          (vol-parts '()))
      (for-each
        (lambda (part)
          (cond
           ((string? part)
            (if relocate-volatile?
              (let-values (((st vols) (agent-shield-partition-text part)))
                (when (fx> (string-length st) 0) (set! st-parts (cons st st-parts)))
                (for-each (lambda (v) (set! vol-parts (cons v vol-parts))) vols))
              (set! st-parts (cons part st-parts))))
           ((hash-table? part)
            (let* ((txt (let ((t (%hget part "text"))) (if (string? t) t "")))
                   (cc (%hget part "cache_control"))
                   (cc-type (and (hash-table? cc) (%hget cc "type")))
                   (is-vol? (or (eq? (%hget part "volatile") #t)
                                (equal? cc-type "volatile")))
                   (is-pin? (and (not is-vol?)
                                 (or (equal? cc-type "ephemeral")
                                     (equal? cc-type "pinned")))))
              (when (fx> (string-length txt) 0)
                (cond
                 ((and relocate-volatile? is-vol?)
                  (set! vol-parts (cons (%string-trim-spaces txt) vol-parts)))
                 (is-pin?
                  (if relocate-volatile?
                    (let-values (((st vols) (agent-shield-partition-text txt)))
                      (when (fx> (string-length st) 0) (set! pin-parts (cons st pin-parts)))
                      (for-each (lambda (v) (set! vol-parts (cons v vol-parts))) vols))
                    (set! pin-parts (cons txt pin-parts))))
                 (else
                  (if relocate-volatile?
                    (let-values (((st vols) (agent-shield-partition-text txt)))
                      (when (fx> (string-length st) 0) (set! st-parts (cons st st-parts)))
                      (for-each (lambda (v) (set! vol-parts (cons v vol-parts))) vols))
                    (set! st-parts (cons txt st-parts))))))))))
        content)
      (values (%join-strings (reverse st-parts) "\n")
              (%join-strings (reverse pin-parts) "\n")
              (reverse vol-parts))))
   (else (values "" "" '()))))

;; ============================================================================
;; 4. Four-Stratum C4 Message Stratification & Receipt Synthesis
;; ============================================================================

(defstruct shield-plan
  ((stratum0-sys             : :string)
   (stratum1-pinned          : :list)     ; list of (role . text) or hash msg
   (stratum2-stable          : :list)     ; list of hash msg
   (stratum3-volatile-blocks : :list)     ; list of volatile strings relocated from S0/S1/S2
   (stratum3-late-sys        : :list)     ; list of (role . text) late system/developer msgs
   (stratum3-tail-msgs       : :list)     ; compacted summaries + active final user turn
   (relocated-volatile-count : :fixnum)
   (relocated-late-sys-count : :fixnum)
   (compaction-detected?     : :boolean))
  final: #t)

(def (%norm-role r)
  => :string
  (cond
   ((not (string? r)) "user")
   ((string=? r "developer") "system")
   (else r)))

(def (%msg-explicit-pinned? m)
  => :boolean
  (and (hash-table? m)
       (or (let ((cc (%hget m "cache_control")))
             (and (hash-table? cc)
                  (let ((ct (%hget cc "type")))
                    (or (equal? ct "ephemeral") (equal? ct "pinned")))))
           (let ((st (%hget m "stratum")))
             (and (fixnum? st) (fx= st 1))))))

(def (%msg-explicit-volatile? m)
  => :boolean
  (and (hash-table? m)
       (or (eq? (%hget m "volatile") #t)
           (let ((cc (%hget m "cache_control")))
             (and (hash-table? cc) (equal? (%hget cc "type") "volatile"))))))

(def (%msg-compacted? m (text : :string))
  => :boolean
  (or (and (hash-table? m) (eq? (%hget m "compacted") #t))
      (agent-shield-compaction-text? text)))

(def (%clone-msg-with-content m (new-content : :string))
  (let ((out (make-hash-table)))
    (when (hash-table? m)
      (hash-for-each (lambda (k v) (hash-put! out k v)) m))
    (hash-put! out "content" new-content)
    out))

(def (agent-shield-stratify-messages (msgs : :list)
                                     (relocate-volatile? : :boolean := #t)
                                     (preserve-compaction? : :boolean := #t))
  => shield-plan
  (let* ((n (length msgs))
         (last-idx (fx- n 1))
         (s0-parts '())
         (s1-msgs '())
         (s2-msgs '())
         (vol-blocks '())
         (late-sys '())
         (tail-msgs '())
         (seen-non-sys? #f)
         (saw-compaction? #f)
         (late-sys-cnt 0))
    (let lp ((xs msgs :- :list) (idx 0 :- :fixnum))
      (when (pair? xs)
        (let* ((m (car xs))
               (raw-role (and (hash-table? m) (%hget m "role")))
               (role (%norm-role raw-role))
               (is-sys? (string=? role "system"))
               (is-last? (fx= idx last-idx))
               (raw-content (and (hash-table? m) (%hget m "content")))
               (has-tcalls? (and (hash-table? m) (list? (%hget m "tool_calls"))
                                 (pair? (%hget m "tool_calls")))))
          (let-values (((st-txt pin-txt vols)
                        (agent-shield-partition-content raw-content relocate-volatile?)))
            (for-each (lambda (v) (set! vol-blocks (cons v vol-blocks))) vols)
            (when (fx> (string-length pin-txt) 0)
              (set! s1-msgs (cons (%clone-msg-with-content
                                    (hash ("role" (if is-sys? "system" role)))
                                    pin-txt)
                                  s1-msgs)))
            (cond
             ;; Leading primary system/developer messages -> Stratum 0 (immutable core)
             ((and is-sys? (not seen-non-sys?))
              (cond
               ((and relocate-volatile? (%msg-explicit-volatile? m))
                (when (fx> (string-length st-txt) 0)
                  (set! vol-blocks (cons st-txt vol-blocks))))
               ((%msg-explicit-pinned? m)
                (when (fx> (string-length st-txt) 0)
                  (set! s1-msgs (cons (%clone-msg-with-content m st-txt) s1-msgs))))
               (else
                (when (fx> (string-length st-txt) 0)
                  (set! s0-parts (cons st-txt s0-parts))))))
             ;; Late secondary system/developer message injected mid-conversation (SGLang #49550)
             ((and is-sys? seen-non-sys? relocate-volatile?)
              (set! late-sys-cnt (fx+ late-sys-cnt 1))
              (when (fx> (string-length st-txt) 0)
                (set! late-sys (cons (cons "system" st-txt) late-sys))))
             ;; Pinned repo / ephemeral document message -> Stratum 1
             ((and (not is-last?) (%msg-explicit-pinned? m))
              (set! seen-non-sys? #t)
              (when (or (fx> (string-length st-txt) 0) has-tcalls?)
                (set! s1-msgs (cons (%clone-msg-with-content m st-txt) s1-msgs))))
             ;; Explicit volatile message -> Stratum 3
             ((and relocate-volatile? (%msg-explicit-volatile? m))
              (set! seen-non-sys? #t)
              (when (fx> (string-length st-txt) 0)
                (set! vol-blocks (cons st-txt vol-blocks))))
             ;; Active final turn -> Stratum 3 tail
             (is-last?
              (set! seen-non-sys? #t)
              (when (and preserve-compaction? (%msg-compacted? m st-txt))
                (set! saw-compaction? #t))
              (set! tail-msgs (cons (%clone-msg-with-content m st-txt) tail-msgs)))
             ;; Compacted history summary -> Stratum 3 tail (never pollutes Stratum 0/1!)
             ((and preserve-compaction? (%msg-compacted? m st-txt))
              (set! seen-non-sys? #t)
              (set! saw-compaction? #t)
              (set! tail-msgs (cons (%clone-msg-with-content m st-txt) tail-msgs)))
             ;; Stable non-compacted history turn -> Stratum 2 (if no compaction seen yet, else Stratum 3)
             (else
              (set! seen-non-sys? #t)
              (if saw-compaction?
                (set! tail-msgs (cons (%clone-msg-with-content m st-txt) tail-msgs))
                (set! s2-msgs (cons (%clone-msg-with-content m st-txt) s2-msgs)))))))
        (lp (cdr xs) (fx+ idx 1))))
    (let ((vols-ordered (reverse vol-blocks)))
      (make-shield-plan
        (%join-strings (reverse s0-parts) "\n\n")
        (reverse s1-msgs)
        (reverse s2-msgs)
        vols-ordered
        (reverse late-sys)
        (reverse tail-msgs)
        (length vols-ordered)
        late-sys-cnt
        saw-compaction?))))

(def (%emit-one-msg! p m (role-prefix : :string) (role-suffix : :string) (turn-end : :string)
                     (tool-role : :string) (tool-open : :string) (tool-close : :string))
  => :void
  (let* ((role (%norm-role (and (hash-table? m) (%hget m "role"))))
         (content (let ((c (and (hash-table? m) (%hget m "content"))))
                    (if (string? c) c "")))
         (tcalls (and (hash-table? m) (%hget m "tool_calls"))))
    (cond
     ((string=? role "tool")
      (display role-prefix p) (display tool-role p) (display role-suffix p)
      (display tool-open p) (display content p) (display tool-close p)
      (display turn-end p))
     ((and (string=? role "assistant") (list? tcalls) (pair? tcalls))
      (display role-prefix p) (display "assistant" p) (display role-suffix p)
      (let ()
        (def (emit-one-tc tc)
          (let* ((fn (and (hash-table? tc) (%hget tc "function")))
                 (fname (and (hash-table? fn) (%hget fn "name")))
                 (fargs (and (hash-table? fn) (%hget fn "arguments"))))
            (if (and (string? fname) (string? fargs))
              (begin
                (display "{\"name\":\"" p)
                (display fname p)
                (display "\",\"arguments\":" p)
                (display fargs p)
                (display "}" p)
                #t)
              #f)))
        (if (pair? (cdr tcalls))
          (begin
            (display "[" p)
            (let tlp ((ts tcalls) (first? #t))
              (when (pair? ts)
                (unless first? (display "," p))
                (emit-one-tc (car ts))
                (tlp (cdr ts) #f)))
            (display "]" p))
          (unless (emit-one-tc (car tcalls))
            (display content p))))
      (display turn-end p))
     (else
      (display role-prefix p) (display role p) (display role-suffix p)
      (display content p)
      (display turn-end p)))))

;; Render a `shield-plan` using explicit dialect strings.
;; Returns `(values full-prompt s0-end s1-end s2-end spine-char-len)`.
;; Note: renders each stratum into its own string port before concatenating
;; (in Gambit Scheme `get-output-string` drains the port buffer!).
(def (agent-shield-render-stratified (plan : shield-plan)
                                     (tools-block :? :string)
                                     (bos : :string)
                                     (role-prefix : :string)
                                     (role-suffix : :string)
                                     (turn-end : :string)
                                     (tool-role : :string)
                                     (tool-open : :string)
                                     (tool-close : :string))
  (using (pl plan :- shield-plan)
    (let* ((has-tools? (and (string? tools-block) (fx> (string-length tools-block) 0)))
           (has-s0? (fx> (string-length pl.stratum0-sys) 0))
           ;; ── Stratum 0: BOS + Static primary system + canonical name-sorted tools ──
           (s0-str
            (:- (call-with-output-string
                  (lambda (p)
                    (when (fx> (string-length bos) 0)
                      (display bos p))
                    (when (or has-s0? has-tools?)
                      (display role-prefix p)
                      (display "system" p)
                      (display role-suffix p)
                      (when has-s0?
                        (display pl.stratum0-sys p))
                      (when (and has-s0? has-tools?)
                        (display "\n\n" p))
                      (when has-tools?
                        (display tools-block p))
                      (display turn-end p))))
                :string))
           ;; ── Stratum 1: Pinned repo / ephemeral / cartridge context ──
           (s1-str
            (:- (call-with-output-string
                  (lambda (p)
                    (for-each
                      (lambda (m)
                        (%emit-one-msg! p m role-prefix role-suffix turn-end tool-role tool-open tool-close))
                      pl.stratum1-pinned)))
                :string))
           ;; ── Stratum 2: Stable pre-compaction history ──
           (s2-str
            (:- (call-with-output-string
                  (lambda (p)
                    (for-each
                      (lambda (m)
                        (%emit-one-msg! p m role-prefix role-suffix turn-end tool-role tool-open tool-close))
                      pl.stratum2-stable)))
                :string))
           ;; ── Stratum 3: Relocated volatile tail + late system/developer + compacted & active turn ──
           (s3-str
            (:- (call-with-output-string
                  (lambda (p)
                    (when (or (pair? pl.stratum3-volatile-blocks) (pair? pl.stratum3-late-sys))
                      (display role-prefix p)
                      (display "system" p)
                      (display role-suffix p)
                      (display "<dynamic_context>\n" p)
                      (let ((first? #t))
                        (for-each
                          (lambda ((vb :- :string))
                            (when (fx> (string-length vb) 0)
                              (unless first? (display "\n" p))
                              (display vb p)
                              (set! first? #f)))
                          pl.stratum3-volatile-blocks)
                        (for-each
                          (lambda (ls)
                            (let ((txt (cdr ls)))
                              (when (and (string? txt) (fx> (string-length txt) 0))
                                (unless first? (display "\n" p))
                                (display txt p)
                                (set! first? #f))))
                          pl.stratum3-late-sys))
                      (display "\n</dynamic_context>" p)
                      (display turn-end p))
                    (for-each
                      (lambda (m)
                        (%emit-one-msg! p m role-prefix role-suffix turn-end tool-role tool-open tool-close))
                      pl.stratum3-tail-msgs)
                    (display role-prefix p)
                    (display "assistant" p)
                    (display role-suffix p)))
                :string))
           (s0-len (if (or has-s0? has-tools?) (string-length s0-str) 0))
           (s0-end (string-length s0-str))
           (s1-end (fx+ s0-end (string-length s1-str)))
           (s2-end (fx+ s1-end (string-length s2-str)))
           (full (string-append s0-str s1-str s2-str s3-str))
           (spine-end (cond
                       ((fx> (string-length s1-str) 0) s1-end)
                       ((fx> s0-len 0) s0-end)
                       (else 0))))
      (values full (if (fx> s0-len 0) s0-end 0) s1-end s2-end spine-end))))

;; Synthesize a standard `c4-receipt` compatible with `build-gen-req`,
;; `extract-stratum-prefix-entries`, Single-Flight leader/follower, Global Spine,
;; and Tier-3 Merkle Disk KV-Cartridges.
(def (agent-shield-build-receipt (full-prompt : :string)
                                 (s0-end : :fixnum)
                                 (s1-end : :fixnum)
                                 (s2-end : :fixnum)
                                 (spine-end : :fixnum)
                                 (scope-key : :string)
                                 (plan : shield-plan)
                                 (reordered-tools? : :boolean)
                                 (cartridge-id :? :string)
                                 (cartridge-pin? : :boolean))
  (using (pl plan :- shield-plan)
    (let ((strata '())
          (spine-hash 0))
      (def (add-stratum! (label : :string) (end-pos : :fixnum))
        (when (and (fx> end-pos 0)
                   (fx< end-pos (string-length full-prompt))
                   (not (let dup? ((xs strata :- :list))
                          => :boolean
                          (cond
                           ((null? xs) #f)
                           ((fx= (hash-ref (car xs) "char_len") end-pos) #t)
                           (else (dup? (cdr xs)))))))
          (let* ((prefix (substring full-prompt 0 end-pos))
                 (h (c4-fnv1a-64-string
                      (string-append scope-key "|c4-shield|" prefix))))
            (set! strata (cons (hash ("stratum" label)
                                     ("hash" h)
                                     ("char_len" end-pos))
                               strata))
            h)))
      (let ((h0 (add-stratum! "s0-system-tools" s0-end))
            (h1 (add-stratum! "s1-pinned-cartridge" s1-end))
            (_h2 (add-stratum! "s2-stable-history" s2-end)))
        (set! spine-hash
              (cond
               ((and (fx= spine-end s1-end) (integer? h1)) h1)
               ((and (fx= spine-end s0-end) (integer? h0)) h0)
               ((integer? h1) h1)
               ((integer? h0) h0)
               (else 0)))
        (let* ((strata-ordered (reverse strata))
               (shield-meta
                (hash ("active" #t)
                      ("relocated_volatile_blocks" pl.relocated-volatile-count)
                      ("relocated_late_system_msgs" pl.relocated-late-sys-count)
                      ("reordered_tools" reordered-tools?)
                      ("compaction_detected" pl.compaction-detected?)
                      ("spine_chars" spine-end)
                      ("stratum_count" (length strata-ordered))
                      ("cartridge_id" (or cartridge-id #!void))
                      ("cartridge_pin" cartridge-pin?))))
          (hash ("mode" "agent-c4-shield")
                ("spine_hash" spine-hash)
                ("spine_char_len" spine-end)
                ("stratum_prefixes" strata-ordered)
                ("producer_contaminated" #f)
                ("agent_shield" shield-meta)))))))

;; One-shot pure entrypoint for tests, PBT, and server adapter.
(def (agent-shield-compile-chat (msgs : :list)
                                (tools-block :? :string)
                                (scope-key : :string)
                                (reordered-tools? : :boolean)
                                (relocate-volatile? : :boolean)
                                (preserve-compaction? : :boolean)
                                (cartridge-id :? :string)
                                (cartridge-pin? : :boolean)
                                (bos : :string)
                                (role-prefix : :string)
                                (role-suffix : :string)
                                (turn-end : :string)
                                (tool-role : :string)
                                (tool-open : :string)
                                (tool-close : :string))
  (let ((plan (agent-shield-stratify-messages msgs relocate-volatile? preserve-compaction?)))
    (let-values (((full s0 s1 s2 spine-end)
                  (agent-shield-render-stratified
                    plan tools-block bos role-prefix role-suffix turn-end
                    tool-role tool-open tool-close)))
      (let ((rcpt (agent-shield-build-receipt
                    full s0 s1 s2 spine-end scope-key plan reordered-tools?
                    cartridge-id cartridge-pin?)))
        (values full rcpt plan)))))
