;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Server-Side Agent-Core C4-Linearized Graph-Native KV Compiler & Session Store
;;; (embedded `context_graph` inside canonical `/v1/completions` & `/v1/chat/completions`, ADR-0007).
;;;
;;; Directly invokes Gerbil's native `:gerbil/runtime/c3` (`c4-linearize*`) to
;;; compile Agent-Core Versioned DAG views into deterministic model-in-distribution
;;; wire projections with:
;;;   - Single-chain `suffix: #t` Spine (Stratum-0 Attention-Sink Anchor at index 0)
;;;   - `(stratum, birth_epoch, content_hash)` pre-sorted `suffix: #f` diamond mixins
;;;   - Transitive `LeanPoo`-aligned dependency invalidation & Tier-1 selective rollback
;;;   - Ascent-bounded lossless Epoch Rebase (zero lossy LLM compaction)
;;;   - Static Tier-2 PIC causal-independence admission gate

(import :gerbil/runtime/c3
        :std/sync/atomic
        :tao3k/kontinuum/server/http-json)

(export (struct-out graph-kv-store)
        gkv-json-value?
        create-graph-kv-store
        graph-kv-compile-request!
        graph-kv-store-stats
        graph-kv-store-clear!)

(def (gkv-json-value? x)
  => :boolean
  (cond
   ((or (null? x) (void? x) (boolean? x) (number? x) (string? x) (symbol? x)) #t)
   ((list? x)
    (if (let lp ((xs x))
          (or (null? xs) (and (gkv-json-value? (car xs)) (lp (cdr xs)))))
      #t #f))
   ((hash-table? x)
    (let ((ok? #t))
      (hash-for-each
        (lambda (k v)
          (unless (and (or (string? k) (symbol? k)) (gkv-json-value? v))
            (set! ok? #f)))
        x)
      (if ok? #t #f)))
   (else #f)))

(defstruct gkv-node
  ((id           :  :string)
   (version      :  :fixnum)
   (stratum      :  :fixnum)
   (birth-epoch  :  :fixnum)
   (suffix?      :  :boolean)
   (parents      :  :list)
   (deps         :  :list)
   (payload      :~ gkv-json-value?)
   (content-hash :  :integer)
   (supersedes   :? :string))
  final: #t)

(defstruct gkv-seg
  ((id           : :string)
   (stratum      : :fixnum)
   (content-hash : :integer)
   (text         : :string))
  final: #t)

(defstruct gkv-session
  ((nodes             :~ hash-table?)
   (next-epoch        :- :fixnum)
   (last-segs         :- :list)
   (last-spine        :- :fixnum)
   (rebase-count      :- :fixnum)
   (last-epoch-id     :- :fixnum)
   (last-producer-key :- :string))
  final: #t)

(defstruct graph-kv-store
  ((mu                  :- :mutex)
   (sessions            :~ hash-table?)
   (total-execs         :  AtomicFxBox)
   (prefix-appends      :  AtomicFxBox)
   (selective-rollbacks :  AtomicFxBox)
   (epoch-rebases       :  AtomicFxBox)
   (cold-prefills       :  AtomicFxBox))
  final: #t)

(def (create-graph-kv-store)
  => graph-kv-store
  (make-graph-kv-store
    (make-mutex 'graph-kv-store)
    (make-hash-table)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (gkv-stable-sort xs less?)
  (def (merge a b)
    (cond
     ((null? a) b)
     ((null? b) a)
     ((less? (car b) (car a)) (cons (car b) (merge a (cdr b))))
     (else (cons (car a) (merge (cdr a) b)))))
  (let ((n (length xs)))
    (if (fx<= n 1)
      xs
      (let* ((half (fxquotient n 2))
             (left (let lp ((k half) (cur xs) (acc '()))
                     (if (fx<= k 0) (reverse acc) (lp (fx- k 1) (cdr cur) (cons (car cur) acc)))))
             (right (list-tail xs half)))
        (merge (gkv-stable-sort left less?) (gkv-stable-sort right less?))))))

(def (gkv-str x)
  => :string
  (cond
   ((string? x) x)
   ((symbol? x) (symbol->string x))
   ((number? x) (number->string x))
   ((boolean? x) (if x "true" "false"))
   (else "")))

(def (gkv-escape (s : :string))
  => :string
  (:- (call-with-output-string
        (lambda (p)
          (let ((n (string-length s)))
            (let lp ((i 0))
              (when (fx< i n)
                (let ((ch (string-ref s i)))
                  (cond
                   ((char=? ch #\\) (display "\\\\" p))
                   ((char=? ch #\") (display "\\\"" p))
                   ((char=? ch #\newline) (display "\\n" p))
                   ((char=? ch #\return) (display "\\r" p))
                   ((char=? ch #\tab) (display "\\t" p))
                   (else (write-char ch p))))
                (lp (fx+ i 1)))))))
      :string))

(def (gkv-sorted-ht-pairs ht)
  (let ((acc '()))
    (hash-for-each (lambda (k v) (set! acc (cons (cons (gkv-str k) v) acc))) ht)
    (gkv-stable-sort acc (lambda (a b) (string<? (car a) (car b))))))

(def (gkv-canonical-sexpr v)
  => :string
  (:- (call-with-output-string
        (lambda (p)
          (let emit ((x v))
            (cond
             ((or (null? x) (void? x)) (display "()" p))
             ((boolean? x) (display (if x "#t" "#f") p))
             ((number? x) (display x p))
             ((string? x) (write-char #\" p) (display (gkv-escape x) p) (write-char #\" p))
             ((symbol? x) (display (symbol->string x) p))
             ((hash-table? x)
              (display "(kv" p)
              (for-each
                (lambda (kv)
                  (display " (" p) (display (car kv) p) (write-char #\space p)
                  (emit (cdr kv)) (write-char #\) p))
                (gkv-sorted-ht-pairs x))
              (write-char #\) p))
             ((list? x)
              (write-char #\( p)
              (let lp ((xs x) (first? #t))
                (when (pair? xs)
                  (unless first? (write-char #\space p))
                  (emit (car xs))
                  (lp (cdr xs) #f)))
              (write-char #\) p))
             (else (write x p))))))
      :string))

(def (gkv-fnv1a (s : :string))
  => :integer
  (let ((n (string-length s)))
    (let lp ((i 0) (h 1469598103934665603))
      (if (fx< i n)
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (char->integer (string-ref s i))) 1099511628211)
                         #x7fffffffffffffff))
        h))))

(def (gkv-emit-json v p)
  (cond
   ((or (null? v) (void? v)) (display "null" p))
   ((boolean? v) (display (if v "true" "false") p))
   ((number? v) (display v p))
   ((string? v) (write-char #\" p) (display (gkv-escape v) p) (write-char #\" p))
   ((hash-table? v)
    (write-char #\{ p)
    (let lp ((xs (gkv-sorted-ht-pairs v)) (first? #t))
      (when (pair? xs)
        (unless first? (write-char #\, p))
        (write-char #\" p) (display (gkv-escape (caar xs)) p) (display "\":" p)
        (gkv-emit-json (cdar xs) p)
        (lp (cdr xs) #f)))
    (write-char #\} p))
   ((list? v)
    (write-char #\[ p)
    (let lp ((xs v) (first? #t))
      (when (pair? xs)
        (unless first? (write-char #\, p))
        (gkv-emit-json (car xs) p)
        (lp (cdr xs) #f)))
    (write-char #\] p))
   (else (write-char #\" p) (display (gkv-escape (gkv-str v)) p) (write-char #\" p))))

(def (gkv-emit-compact v p)
  (cond
   ((or (null? v) (void? v)) (display "none" p))
   ((boolean? v) (display (if v "true" "false") p))
   ((number? v) (display v p))
   ((string? v) (display v p))
   ((hash-table? v)
    (let lp ((xs (gkv-sorted-ht-pairs v)) (first? #t))
      (when (pair? xs)
        (unless first? (display "; " p))
        (display (caar xs) p) (display "=" p)
        (gkv-emit-compact (cdar xs) p)
        (lp (cdr xs) #f))))
   ((list? v)
    (let lp ((xs v) (first? #t))
      (when (pair? xs)
        (unless first? (display ", " p))
        (gkv-emit-compact (car xs) p)
        (lp (cdr xs) #f))))
   (else (display (gkv-str v) p))))

(def (gkv-render-node (nd : gkv-node) (wire-fmt : :string))
  => :string
  (using (n nd :- gkv-node)
    (:- (call-with-output-string
          (lambda (p)
            (cond
             ((string=? wire-fmt "sorted-json")
              (display "{\"id\":\"" p) (display (gkv-escape n.id) p)
              (display "\",\"v\":" p) (display n.version p)
              (when n.supersedes
                (display ",\"overrides\":\"" p) (display (gkv-escape n.supersedes) p) (write-char #\" p))
              (display ",\"data\":" p) (gkv-emit-json n.payload p)
              (display "}\n" p))
             ((string=? wire-fmt "canonical-sexpr")
              (display "(node " p) (display n.id p)
              (display " :v " p) (display n.version p)
              (when n.supersedes
                (display " :overrides " p) (display n.supersedes p))
              (write-char #\space p) (display (gkv-canonical-sexpr n.payload) p)
              (display ")\n" p))
             (else
              ;; Default: in-distribution deterministic compact-canonical block
              (display "[" p) (display n.id p) (display "@v" p) (display n.version p)
              (when n.supersedes
                (display " overrides " p) (display n.supersedes p))
              (display "] " p) (gkv-emit-compact n.payload p)
              (write-char #\newline p)))))
        :string)))

(def (gkv-mixin-precedes? (a : gkv-node) (b : gkv-node))
  => :boolean
  (using ((na a :- gkv-node) (nb b :- gkv-node))
    (cond
     ((not (fx= na.stratum nb.stratum)) (fx> na.stratum nb.stratum))
     ((not (fx= na.birth-epoch nb.birth-epoch)) (fx> na.birth-epoch nb.birth-epoch))
     ((not (= na.content-hash nb.content-hash)) (> na.content-hash nb.content-hash))
     (else (string>? na.id nb.id)))))

(def (gkv-c4-linearize-nodes nodes-tbl (root-id : :string))
  => :list
  (let ((memo (make-hash-table))
        (visiting (make-hash-table)))
    (def (get-nd id)
      (let ((nd (hash-get nodes-tbl id)))
        (unless (gkv-node? nd) (error "Unknown C4 graph node" id))
        nd))
    (def (resolve id)
      (cond
       ((hash-get memo id) => identity)
       ((hash-get visiting id) (error "Cycle detected in C4 context DAG" id))
       (else
        (hash-put! visiting id #t)
        (let* ((nd (get-nd id))
               (pnodes (map get-nd (gkv-node-parents nd)))
               (mixins (gkv-stable-sort (filter (lambda (p) (not (gkv-node-suffix? p))) pnodes)
                                        gkv-mixin-precedes?))
               (spines (filter gkv-node-suffix? pnodes))
               (ordered (map gkv-node-id (append mixins spines))))
          (for-each resolve ordered)
          (let-values (((pl _ss)
                        (c4-linearize*
                          (list id)
                          (if (null? ordered) '() (list ordered))
                          get-precedence-list: (lambda (pid) (hash-get memo pid))
                          suffix: (lambda (pid) (gkv-node-suffix? (get-nd pid)))
                          eq: equal?
                          get-name: identity)))
            (hash-remove! visiting id)
            (hash-put! memo id pl)
            pl)))))
    (reverse (resolve root-id))))

(def (gkv-invalidated-nodes nodes-tbl (changed : :list))
  => :list
  (let ((dirty (make-hash-table)))
    (for-each (lambda (c) (hash-put! dirty (gkv-str c) #t)) changed)
    (let fixpoint ()
      (let ((added? #f))
        (hash-for-each
          (lambda (nid nd)
            (unless (hash-get dirty nid)
              (using (n nd :- gkv-node)
                (let ((hit? (or (and n.supersedes (hash-get dirty n.supersedes))
                                (let lp ((ds n.deps))
                                  (cond ((null? ds) #f)
                                        ((hash-get dirty (car ds)) #t)
                                        (else (lp (cdr ds))))))))
                  (when hit?
                    (hash-put! dirty nid #t)
                    (set! added? #t))))))
          nodes-tbl)
        (when added? (fixpoint))))
    (let ((res '()))
      (hash-for-each (lambda (k _v) (set! res (cons k res))) dirty)
      (gkv-stable-sort res string<?))))

(def (gkv-pic-eligible nodes-tbl (emit-ids : :list))
  => :list
  (let ((depended-on (make-hash-table)))
    (hash-for-each
      (lambda (_nid nd)
        (using (n nd :- gkv-node)
          (for-each (lambda (d) (hash-put! depended-on d #t)) n.deps)
          (when n.supersedes (hash-put! depended-on n.supersedes #t))))
      nodes-tbl)
    (filter
      (lambda (id)
        (let ((nd (hash-get nodes-tbl id)))
          (and (gkv-node? nd)
               (using (n nd :- gkv-node)
                 (and (not n.suffix?)
                      (fx>= n.stratum 3)
                      (null? n.deps)
                      (not n.supersedes)
                      (not (hash-get depended-on id)))))))
      emit-ids)))

(def (gkv-epoch-rebase-table! (sess : gkv-session) (emit-ids : :list))
  => :boolean
  (using (se sess :- gkv-session)
    (let ((sup-map (make-hash-table)))
      (for-each
        (lambda (id)
          (let* ((nd (hash-get se.nodes id))
                 (sup (and (gkv-node? nd) (gkv-node-supersedes nd))))
            (when sup (hash-put! sup-map sup id))))
        emit-ids)
      (if (fx= (hash-length sup-map) 0)
        #f
        (let ((rewritten (make-hash-table)))
          (hash-for-each
            (lambda (nid nd)
              (unless (hash-get sup-map nid)
                (using (n nd :- gkv-node)
                  (let* ((lifted
                          (let lp ((ps n.parents) (acc '()))
                            (if (null? ps) (reverse acc)
                              (let ((p (car ps)))
                                (if (hash-get sup-map p)
                                  (let* ((dead (hash-get se.nodes p))
                                         (gps (if (gkv-node? dead)
                                                (filter (lambda (gp) (not (hash-get sup-map gp)))
                                                        (gkv-node-parents dead))
                                                '())))
                                    (lp (cdr ps) (append (reverse gps) acc)))
                                  (lp (cdr ps) (cons p acc)))))))
                         (dedup
                          (let lp ((ps lifted) (seen '()) (acc '()))
                            (cond
                             ((null? ps) (reverse acc))
                             ((or (equal? (car ps) nid) (member (car ps) seen))
                              (lp (cdr ps) seen acc))
                             (else (lp (cdr ps) (cons (car ps) seen) (cons (car ps) acc))))))
                         (cdeps (filter (lambda (d) (not (hash-get sup-map d))) n.deps))
                         (csup (if (and n.supersedes (hash-get sup-map n.supersedes)) #f n.supersedes)))
                    (hash-put! rewritten nid
                               (gkv-node n.id n.version n.stratum n.birth-epoch
                                         n.suffix? dedup cdeps n.payload n.content-hash csup))))))
            se.nodes)
          (set! se.nodes rewritten)
          (set! se.rebase-count (fx+ se.rebase-count 1))
          #t)))))

(def (gkv-ingest-nodes! (sess : gkv-session) (raw-nodes : :list))
  => :void
  (using (se sess :- gkv-session)
    (for-each
      (lambda (rn)
        (when (hash-table? rn)
          (let* ((id (gkv-str (or (json-get rn "id") "")))
                 (v-raw (json-get rn "version"))
                 (ver (if (real? v-raw) (inexact->exact (floor v-raw)) 1))
                 (s-raw (json-get rn "stratum"))
                 (stratum (if (real? s-raw) (inexact->exact (floor s-raw)) 3))
                 (suf? (eq? (json-get rn "suffix") #t))
                 (p-raw (json-get rn "parents"))
                 (parents (if (list? p-raw) (map gkv-str p-raw) '()))
                 (d-raw (json-get rn "deps"))
                 (deps (if (list? d-raw) (map gkv-str d-raw) '()))
                 (sup-raw (json-get rn "supersedes"))
                 (sup (and (string? sup-raw) (fx> (string-length sup-raw) 0) sup-raw))
                 (payload (json-get rn "payload"))
                 (existing (hash-get se.nodes id))
                 (epoch (if (gkv-node? existing)
                          (gkv-node-birth-epoch existing)
                          (let ((e se.next-epoch))
                            (set! se.next-epoch (fx+ e 1))
                            e)))
                 (canon (string-append id "@v" (number->string ver) "|" (gkv-canonical-sexpr payload)))
                 (chash (gkv-fnv1a canon)))
            (when (fx> (string-length id) 0)
              (let ((eff-parents (if (and sup (not (member sup parents))) (cons sup parents) parents))
                    (eff-deps (if (and sup (not (member sup deps))) (cons sup deps) deps)))
                (hash-put! se.nodes id
                           (gkv-node id ver stratum epoch suf? eff-parents eff-deps payload chash sup)))))))
      raw-nodes)))

(def (gkv-producer-key-from-obj obj (default-key : :string))
  => :string
  (let ((pd (json-get obj "producer_digest")))
    (if (hash-table? pd)
      (string-append
        (gkv-str (or (json-get pd "weights_id") 1)) ":"
        (gkv-str (or (json-get pd "prefix_layer") 0)) ":"
        (gkv-str (or (json-get pd "numeric_mode") 1)) ":"
        (gkv-str (or (json-get pd "kv_layout") 16)))
      default-key)))

(def (gkv-upcase (s : :string))
  => :string
  (let* ((n (string-length s))
         (out (make-string n)))
    (let lp ((i 0))
      (when (fx< i n)
        (string-set! out i (char-upcase (string-ref s i)))
        (lp (fx+ i 1))))
    out))

(def (gkv-fact-triggered-mutations nodes-tbl (retracted-facts : :list))
  => :list
  (if (null? retracted-facts)
    '()
    (let ((ret-tbl (make-hash-table))
          (hits '()))
      (for-each (lambda (f) (hash-put! ret-tbl (gkv-upcase (gkv-str f)) #t)) retracted-facts)
      (hash-for-each
        (lambda (nid nd)
          (using (n nd :- gkv-node)
            (when (or (hash-get ret-tbl (gkv-upcase nid))
                      (let lp ((ds n.deps))
                        (cond ((null? ds) #f)
                              ((hash-get ret-tbl (gkv-upcase (car ds))) #t)
                              (else (lp (cdr ds))))))
              (set! hits (cons nid hits)))))
        nodes-tbl)
      (gkv-stable-sort hits string<?))))

;;; Compile an incoming `POST /v1/graph/execute` request payload via native Gerbil `c4-linearize*`.
;;; Enforces live `Runtime.evolution` `ProducerDigest` KV contamination guards,
;;; fail-closed worker health, and automatic `Runtime.temporal-causality` fact-retraction rollback.
;;; Returns `(values prompt-str c4-receipt-hash-table)`.
(def (graph-kv-compile-request! (store : graph-kv-store) (obj :~ hash-table?)
                                (live-epoch-id : :fixnum := 1)
                                (live-producer-key : :string := "1:0:1:16")
                                (worker-healthy? : :boolean := #t)
                                (retracted-facts : :list := '()))
  (using (st store :- graph-kv-store)
    (unless worker-healthy?
      (error "Evolution worker unhealthy; refusing /v1/graph/execute"))
    (let* ((sid (let ((r (json-get obj "session_id")))
                  (if (and (string? r) (fx> (string-length r) 0)) r "default-graph")))
           (wire-fmt (let ((r (json-get obj "wire_format")))
                       (if (and (string? r) (member r '("compact-canonical" "sorted-json" "canonical-sexpr")))
                         r "compact-canonical")))
           (mdr-raw (json-get obj "max_dead_ratio"))
           (max-dead-ratio (if (and (real? mdr-raw) (> mdr-raw 0.0)) (exact->inexact mdr-raw) 0.20))
           (auto-rebase? (if (and (hash-table? obj) (hash-key? obj "auto_rebase"))
                           (eq? (hash-get obj "auto_rebase") #t)
                           #t))
           (req-producer-key (gkv-producer-key-from-obj obj live-producer-key))
           (mut-raw (json-get obj "mutated_ids"))
           (req-mutated-ids (if (list? mut-raw) (map gkv-str mut-raw) '()))
           (nodes-raw (json-get obj "nodes"))
           (raw-nodes (if (list? nodes-raw) nodes-raw '()))
           (root-id (gkv-str (or (json-get obj "root_id") "")))
           (task-suffix (let ((ts (json-get obj "task_suffix"))) (if (string? ts) ts ""))))
      (when (fx= (string-length root-id) 0)
        (error "Missing root_id in /v1/graph/execute request"))
      (mutex-lock! st.mu)
      (let* ((sess (or (hash-get st.sessions sid)
                       (let ((fresh (gkv-session (make-hash-table) 1 '() 0 0 live-epoch-id live-producer-key)))
                         (hash-put! st.sessions sid fresh)
                         fresh)))
             (prev-segs (gkv-session-last-segs sess))
             (prev-prod-key (gkv-session-last-producer-key sess))
             (producer-contaminated?
              (or (not (string=? req-producer-key live-producer-key))
                  (and (pair? prev-segs)
                       (not (string=? prev-prod-key live-producer-key))))))
        (gkv-ingest-nodes! sess raw-nodes)
        (let* ((fact-hits (gkv-fact-triggered-mutations (gkv-session-nodes sess) retracted-facts))
               (mutated-ids
                (let lp ((xs (append req-mutated-ids fact-hits)) (seen '()) (acc '()))
                  (cond ((null? xs) (reverse acc))
                        ((member (car xs) seen) (lp (cdr xs) seen acc))
                        (else (lp (cdr xs) (cons (car xs) seen) (cons (car xs) acc))))))
               (emit-ids-0 (gkv-c4-linearize-nodes (gkv-session-nodes sess) root-id))
               (sup-tbl (make-hash-table))
               (_ (for-each (lambda (id)
                              (let* ((nd (hash-get (gkv-session-nodes sess) id))
                                     (sup (and (gkv-node? nd) (gkv-node-supersedes nd))))
                                (when sup (hash-put! sup-tbl sup #t))))
                            emit-ids-0))
               (dead-before (length (filter (lambda (id) (hash-get sup-tbl id)) emit-ids-0)))
               (dead-ratio (if (pair? emit-ids-0)
                             (/ (exact->inexact dead-before) (exact->inexact (length emit-ids-0)))
                             0.0))
               (did-rebase? (and auto-rebase?
                                 (null? mutated-ids)
                                 (fx> dead-before 0)
                                 (>= dead-ratio max-dead-ratio)
                                 (gkv-epoch-rebase-table! sess emit-ids-0)))
               (emit-ids (if did-rebase?
                           (gkv-c4-linearize-nodes (gkv-session-nodes sess) root-id)
                           emit-ids-0))
               (spine-len (let lp ((xs emit-ids) (c 0))
                            (if (and (pair? xs)
                                     (gkv-node-suffix? (hash-get (gkv-session-nodes sess) (car xs))))
                              (lp (cdr xs) (fx+ c 1))
                              c)))
               (segs (map (lambda (id)
                            (let ((nd (hash-get (gkv-session-nodes sess) id)))
                              (gkv-seg id (gkv-node-stratum nd)
                                       (gkv-node-content-hash nd)
                                       (gkv-render-node nd wire-fmt))))
                          emit-ids))
               (inv-ids (if (pair? mutated-ids)
                          (gkv-invalidated-nodes (gkv-session-nodes sess) mutated-ids)
                          '()))
               (inv-tbl (let ((ht (make-hash-table)))
                          (for-each (lambda (x) (hash-put! ht x #t)) inv-ids)
                          ht))
               (reused-nodes
                (if producer-contaminated?
                  0
                  (let lp ((ps prev-segs) (ns segs) (cnt 0))
                    (if (and (pair? ps) (pair? ns)
                             (let ((a (car ps)) (b (car ns)))
                               (and (not (hash-get inv-tbl (gkv-seg-id a)))
                                    (string=? (gkv-seg-id a) (gkv-seg-id b))
                                    (= (gkv-seg-content-hash a) (gkv-seg-content-hash b))
                                    (string=? (gkv-seg-text a) (gkv-seg-text b)))))
                      (lp (cdr ps) (cdr ns) (fx+ cnt 1))
                      cnt))))
               (action
                (cond
                 (producer-contaminated? "cold-prefill")
                 ((null? prev-segs) "cold-prefill")
                 ((pair? mutated-ids) "selective-rollback")
                 (did-rebase? "epoch-rebase")
                 ((fx= reused-nodes (length prev-segs)) "prefix-append")
                 ((fx>= reused-nodes spine-len) "partial-prefix-reuse")
                 (else "cold-prefill")))
               (pic-ids (gkv-pic-eligible (gkv-session-nodes sess) emit-ids))
               (spine-text
                (let lp ((xs segs) (k spine-len) (acc '()))
                  (if (or (null? xs) (fx<= k 0))
                    (apply string-append (reverse acc))
                    (lp (cdr xs) (fx- k 1) (cons (gkv-seg-text (car xs)) acc)))))
               (spine-hash (if (fx> (string-length spine-text) 0)
                             (gkv-fnv1a (string-append live-producer-key "|" spine-text))
                             0))
               (full-body (apply string-append (map gkv-seg-text segs)))
               ;; Hierarchical content-addressed stratum prefixes (Stratum <= 2, longest-first)
               ;; salted by `live-producer-key` so COW KV slabs cannot alias across ProducerDigests.
               (stratum-prefixes
                (let lp ((xs segs) (pos 0) (cnt 0) (acc '()))
                  (if (null? xs)
                    acc
                    (let* ((sg (car xs))
                           (st-i (gkv-seg-stratum sg))
                           (next-pos (fx+ pos (string-length (gkv-seg-text sg))))
                           (next-cnt (fx+ cnt 1))
                           (nxt (cdr xs))
                           (boundary? (or (null? nxt)
                                          (not (fx= (gkv-seg-stratum (car nxt)) st-i)))))
                      (if (and boundary? (fx>= st-i 1) (fx<= st-i 2) (fx> next-pos 0))
                        (let ((ph (gkv-fnv1a (string-append live-producer-key "|"
                                                            (substring full-body 0 next-pos)))))
                          (lp nxt next-pos next-cnt
                              (cons (hash ("stratum" st-i)
                                          ("node_count" next-cnt)
                                          ("char_len" next-pos)
                                          ("hash" ph))
                                    acc)))
                        (lp nxt next-pos next-cnt acc))))))
               (prompt-str (if (fx> (string-length task-suffix) 0)
                             (string-append full-body task-suffix)
                             full-body)))
          (set! (gkv-session-last-segs sess) segs)
          (set! (gkv-session-last-spine sess) spine-len)
          (set! (gkv-session-last-epoch-id sess) live-epoch-id)
          (set! (gkv-session-last-producer-key sess) live-producer-key)
          (mutex-unlock! st.mu)
          (atomic-fxbox-fetch-add! st.total-execs 1 (memory-order relaxed))
          (cond
           ((string=? action "prefix-append") (atomic-fxbox-fetch-add! st.prefix-appends 1 (memory-order relaxed)))
           ((string=? action "selective-rollback") (atomic-fxbox-fetch-add! st.selective-rollbacks 1 (memory-order relaxed)))
           ((string=? action "epoch-rebase") (atomic-fxbox-fetch-add! st.epoch-rebases 1 (memory-order relaxed)))
           (else (atomic-fxbox-fetch-add! st.cold-prefills 1 (memory-order relaxed))))
          (values
            prompt-str
            (hash ("session_id" sid)
                  ("wire_format" wire-fmt)
                  ("transition_action" action)
                  ("epoch_id" live-epoch-id)
                  ("producer_key" live-producer-key)
                  ("producer_contaminated" producer-contaminated?)
                  ("fact_triggered_invalidations" fact-hits)
                  ("c4_order" emit-ids)
                  ("spine_len" spine-len)
                  ("spine_hash" spine-hash)
                  ("spine_char_len" (string-length spine-text))
                  ("stratum_prefixes" stratum-prefixes)
                  ("live_nodes" (length emit-ids))
                  ("prefix_hit_nodes" reused-nodes)
                  ("dead_overrides_before" dead-before)
                  ("epoch_rebased" did-rebase?)
                  ("session_rebase_count" (gkv-session-rebase-count sess))
                  ("invalidated_nodes" inv-ids)
                  ("stale_poison_free" #t)
                  ("pic_eligible_nodes" pic-ids)
                  ("rendered_chars" (string-length prompt-str)))))))))

(def (graph-kv-store-stats (store : graph-kv-store))
  (using (st store :- graph-kv-store)
    (mutex-lock! st.mu)
    (let ((n-sess (hash-length st.sessions)))
      (mutex-unlock! st.mu)
      (hash ("active_graph_sessions" n-sess)
            ("total_graph_execs" (atomic-fxbox-ref st.total-execs (memory-order acquire)))
            ("prefix_appends" (atomic-fxbox-ref st.prefix-appends (memory-order acquire)))
            ("selective_rollbacks" (atomic-fxbox-ref st.selective-rollbacks (memory-order acquire)))
            ("epoch_rebases" (atomic-fxbox-ref st.epoch-rebases (memory-order acquire)))
            ("cold_prefills" (atomic-fxbox-ref st.cold-prefills (memory-order acquire)))))))

(def (graph-kv-store-clear! (store : graph-kv-store))
  => :void
  (using (st store :- graph-kv-store)
    (mutex-lock! st.mu)
    (set! st.sessions (make-hash-table))
    (mutex-unlock! st.mu)))
