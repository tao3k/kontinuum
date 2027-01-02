;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Server-Side C4-Linearized Graph-Native KV Session Adapter (`runtime/emmu-kv/features/graph-kv-session/session.ss`):
;;;   Thin HTTP/JSON + ProducerDigest + bi-temporal fact-retraction session adapter
;;;   delegating ALL C4 linearization, canonical S-expr hashing, wire projection,
;;;   transitive invalidation, Tier-2 PIC gating, and lossless epoch-rebase directly
;;;   to the single-source Yuanxu module `:tao3k/kontinuum/compiler/stratum-graph-kv/core`.
;;;   Strictly ZERO `Any` types.

(import "./types.ss"
        :std/sync/atomic
        :std/sync/concurrent
        :tao3k/kontinuum/compiler/stratum-graph-kv/core
        :tao3k/kontinuum/compiler/stratum-graph-kv/ascent-engine
        :tao3k/kontinuum/runtime/emmu-kv/delc-right-affine-algebra
        :tao3k/kontinuum/runtime/emmu-kv/delc-zero-trust-ensemble
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope)

(export
        (interface-out GraphKvSessionIface)
        make-graph-kv-session-iface (struct-out graph-kv-store)
        gkv-json-value?
        create-graph-kv-store
        graph-kv-compile-request!
        graph-kv-store-stats
        graph-kv-store-clear!)

(def (%gkv-json-get obj (key : :string))
  (if (hash-table? obj)
    (let ((v (hash-get obj key)))
      (if (void? v) #f v))
    #f))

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
   (last-spine-hash   :- :integer)
   (rebase-count      :- :fixnum)
   (compaction-count  :- :fixnum)
   (last-epoch-id     :- :fixnum)
   (last-producer-key :- :string)
   (last-gov          :- kv-scope))
  final: #t)

(def (%clone-gkv-session (s : gkv-session)) => gkv-session
  (using (se s :- gkv-session)
    (let ((nt (make-hash-table)))
      (hash-for-each (lambda (k v) (hash-put! nt k v)) se.nodes)
      (gkv-session nt se.next-epoch se.last-segs se.last-spine se.last-spine-hash
                   se.rebase-count se.compaction-count se.last-epoch-id
                   se.last-producer-key se.last-gov))))

(defstruct graph-kv-store
  ((sessions             :- :t)           ;; inline atomic `ConcurrentTable[sid -> gkv-session]` (0 mutexes)
   (session-keys         :  AtomicBox)    ;; lock-free CAS list of registered session IDs for peer spine scan
   (total-execs          :  AtomicFxBox)
   (prefix-appends       :  AtomicFxBox)
   (selective-rollbacks  :  AtomicFxBox)
   (epoch-rebases        :  AtomicFxBox)
   (tail-compactions     :  AtomicFxBox)
   (cold-prefills        :  AtomicFxBox)
   (ascent-evals         :  AtomicFxBox)
   (ascent-pic-admitted  :  AtomicFxBox)
   (ascent-invalidated   :  AtomicFxBox)
   (ascent-shared-spines :  AtomicFxBox)
   (ascent-cycles-rej    :  AtomicFxBox))
  final: #t)

(def (create-graph-kv-store)
  => graph-kv-store
  (make-graph-kv-store
    (make-concurrent-table 64 equal? equal?-hash)
    (make-atomic-box '())
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (gkv-str x)
  => :string
  (if (or (string? x) (symbol? x) (number? x) (boolean? x))
    (c4-id->canonical-str x)
    ""))

(def (gkv-c4-emit-ids (nodes-tbl :~ hash-table?) (root-id : :string))
  => :list
  (reverse
    (c4-linearize-node-table
      nodes-tbl root-id
      gkv-node-id gkv-node-stratum gkv-node-birth-epoch
      gkv-node-content-hash gkv-node-suffix? gkv-node-parents)))

(def (gkv-epoch-rebase-table! (sess : gkv-session) (emit-ids : :list))
  => :boolean
  (using (se sess :- gkv-session)
    (let-values (((rewritten did-rebase?)
                  (c4-epoch-rebase-node-table
                    se.nodes emit-ids
                    gkv-node-parents gkv-node-deps gkv-node-supersedes
                    (lambda (nd parents deps sup)
                      (using (n nd :- gkv-node)
                        (gkv-node n.id n.version n.stratum n.birth-epoch
                                  n.suffix? parents deps n.payload n.content-hash sup))))))
      (when did-rebase?
        (set! se.nodes rewritten)
        (set! se.rebase-count (fx+ se.rebase-count 1)))
      did-rebase?)))

(def (gkv-ingest-nodes! (sess : gkv-session) (raw-nodes : :list))
  => :void
  (using (se sess :- gkv-session)
    (for-each
      (lambda (rn)
        (when (hash-table? rn)
          (let* ((id (gkv-str (or (%gkv-json-get rn "id") "")))
                 (v-raw (%gkv-json-get rn "version"))
                 (ver (if (real? v-raw) (inexact->exact (floor v-raw)) 1))
                 (s-raw (%gkv-json-get rn "stratum"))
                 (stratum (if (real? s-raw) (inexact->exact (floor s-raw)) 3))
                 (suf? (eq? (%gkv-json-get rn "suffix") #t))
                 (p-raw (%gkv-json-get rn "parents"))
                 (parents (if (list? p-raw) (map gkv-str p-raw) '()))
                 (d-raw (%gkv-json-get rn "deps"))
                 (deps (if (list? d-raw) (map gkv-str d-raw) '()))
                 (sup-raw (%gkv-json-get rn "supersedes"))
                 (sup (and (string? sup-raw) (fx> (string-length sup-raw) 0) sup-raw))
                 (payload (%gkv-json-get rn "payload"))
                 (existing (hash-get se.nodes id))
                 (epoch (if (gkv-node? existing)
                          (gkv-node-birth-epoch existing)
                          (let ((e se.next-epoch))
                            (set! se.next-epoch (fx+ e 1))
                            e)))
                 (canon (string-append id "@v" (number->string ver) "|" (c4-sexpr->canonical-string payload)))
                 (chash (c4-fnv1a-64-string canon)))
            (when (fx> (string-length id) 0)
              (let ((eff-parents (if (and sup (not (member sup parents))) (cons sup parents) parents))
                    (eff-deps (if (and sup (not (member sup deps))) (cons sup deps) deps)))
                (hash-put! se.nodes id
                           (gkv-node id ver stratum epoch suf? eff-parents eff-deps payload chash sup)))))))
      raw-nodes)))

(def (gkv-producer-key-from-obj obj (default-key : :string))
  => :string
  (let ((pd (%gkv-json-get obj "producer_digest")))
    (if (hash-table? pd)
      (string-append
        (gkv-str (or (%gkv-json-get pd "weights_id") 1)) ":"
        (gkv-str (or (%gkv-json-get pd "prefix_layer") 0)) ":"
        (gkv-str (or (%gkv-json-get pd "numeric_mode") 1)) ":"
        (gkv-str (or (%gkv-json-get pd "kv_layout") 16)))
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
      (c4-stable-sort hits string<?))))

(def (graph-kv-compile-request! (store : graph-kv-store) (obj :~ hash-table?)
                                (live-epoch-id : :fixnum := 1)
                                (live-producer-key : :string := "1:0:1:16")
                                (worker-healthy? : :boolean := #t)
                                (retracted-facts : :list := '())
                                (req-gov : kv-scope := (default-kv-scope live-producer-key)))
  (using (st store :- graph-kv-store)
    (when (delc-kv-transfer-closed?)
      (error "EMMU-KV transfer plane closed; refusing context_graph compilation"))
    (unless worker-healthy?
      (error "Evolution worker unhealthy; refusing context_graph compilation"))
    (let* ((sid (let ((r (%gkv-json-get obj "session_id")))
                  (if (and (string? r) (fx> (string-length r) 0)) r "default-graph")))
           (wire-fmt (let ((r (%gkv-json-get obj "wire_format")))
                       (if (and (string? r) (member r '("compact-canonical" "sorted-json" "canonical-sexpr")))
                         r "compact-canonical")))
           (mdr-raw (%gkv-json-get obj "max_dead_ratio"))
           (max-dead-ratio (if (and (real? mdr-raw) (> mdr-raw 0.0)) (exact->inexact mdr-raw) 0.20))
           (auto-rebase? (if (and (hash-table? obj) (hash-key? obj "auto_rebase"))
                           (eq? (hash-get obj "auto_rebase") #t)
                           #t))
           (req-producer-key (gkv-producer-key-from-obj obj live-producer-key))
           (scope-key (kv-scope-composite-scope-key req-gov))
           (mut-raw (%gkv-json-get obj "mutated_ids"))
           (req-mutated-ids (if (list? mut-raw) (map gkv-str mut-raw) '()))
           (compact-tail? (eq? (%gkv-json-get obj "compact_tail") #t))
           (drop-raw (%gkv-json-get obj "compact_drop_ids"))
           (compact-drop-ids (if (list? drop-raw) (map gkv-str drop-raw) '()))
           (do-compact? (or compact-tail? (pair? compact-drop-ids)))
           (nodes-raw (%gkv-json-get obj "nodes"))
           (raw-nodes (if (list? nodes-raw) nodes-raw '()))
           (root-id (gkv-str (or (%gkv-json-get obj "root_id") "")))
           (task-suffix (let ((ts (%gkv-json-get obj "task_suffix"))) (if (string? ts) ts ""))))
      (when (fx= (string-length root-id) 0)
        (error "Missing root_id in context_graph request"))
      (let ((ct (:- (struct-atomic-ref graph-kv-store st sessions acquire) ConcurrentTable))
            (res-pair #f))
        (concurrent-table-update! ct sid
          (lambda (existed? old)
            (let* ((sess (if (and existed? (gkv-session? old))
                           (%clone-gkv-session (:- old gkv-session))
                           (gkv-session (make-hash-table) 1 '() 0 0 0 0 live-epoch-id live-producer-key req-gov)))
                   (prev-segs (gkv-session-last-segs sess))
                   (prev-spine-hash (gkv-session-last-spine-hash sess))
                   (prev-prod-key (gkv-session-last-producer-key sess))
                   (prev-gov (gkv-session-last-gov sess)))
              (set! res-pair
                (let-values (((kv-admit? kv-admit-reason)
                      (if (pair? prev-segs)
                        (kv-scope-admit-prefix prev-gov req-gov "" "" #t)
                        (values #t "isolated-prefix-reusable"))))
          (let ((producer-contaminated?
                 (or (not (string=? req-producer-key live-producer-key))
                     (not kv-admit?)
                     (and (pair? prev-segs)
                          (not (string=? prev-prod-key live-producer-key))))))
            (gkv-ingest-nodes! sess raw-nodes)
            (let* ((fact-hits (gkv-fact-triggered-mutations (gkv-session-nodes sess) retracted-facts))
                   (mutated-ids
                    (let lp ((xs (append req-mutated-ids fact-hits)) (seen '()) (acc '()))
                      (cond ((null? xs) (reverse acc))
                            ((member (car xs) seen) (lp (cdr xs) seen acc))
                            (else (lp (cdr xs) (cons (car xs) seen) (cons (car xs) acc))))))
                   (emit-ids-0 (gkv-c4-emit-ids (gkv-session-nodes sess) root-id))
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
                               (gkv-c4-emit-ids (gkv-session-nodes sess) root-id)
                               emit-ids-0))
                   (dropped-tail
                    (if do-compact?
                      (let-values (((compacted n-dropped)
                                    (c4-compact-tail-node-table
                                      (gkv-session-nodes sess)
                                      emit-ids
                                      compact-drop-ids
                                      gkv-node-stratum
                                      gkv-node-suffix?)))
                        (set! (gkv-session-nodes sess) compacted)
                        (set! (gkv-session-compaction-count sess)
                              (fx+ (gkv-session-compaction-count sess) 1))
                        n-dropped)
                      0))
                   (spine-len (let lp ((xs emit-ids) (c 0))
                                (if (and (pair? xs)
                                         (gkv-node-suffix? (hash-get (gkv-session-nodes sess) (car xs))))
                                  (lp (cdr xs) (fx+ c 1))
                                  c)))
                   (segs (map (lambda (id)
                                (let ((nd (hash-get (gkv-session-nodes sess) id)))
                                  (using (n nd :- gkv-node)
                                    (gkv-seg id n.stratum n.content-hash
                                             (c4-render-node-wire-fields n.id n.version n.supersedes n.payload wire-fmt)))))
                              emit-ids))
                   (spine-text
                    (let lp ((xs segs) (k spine-len) (acc '()))
                      (if (or (null? xs) (fx<= k 0))
                        (apply string-append (reverse acc))
                        (lp (cdr xs) (fx- k 1) (cons (gkv-seg-text (car xs)) acc)))))
                   ;; 4-tuple salted spine & stratum hashes: distinct domains, principals, or
                   ;; restriction digests NEVER collide in global HBM/DRAM prefix sharing.
                   (spine-hash (if (fx> (string-length spine-text) 0)
                                 (c4-fnv1a-64-string (string-append scope-key "|" spine-text))
                                 0))
                   ;; Collect peer sessions' salted Spine hashes for Datalog discovery (lock-free)
                   (peer-spines
                    (let lp ((ks (atomic-box-ref st.session-keys (memory-order acquire))) (acc '()))
                      (if (null? ks)
                        acc
                        (let ((other-sid (car ks)))
                          (if (string=? other-sid sid)
                            (lp (cdr ks) acc)
                            (let ((other-sess (concurrent-table-ref ct other-sid #f)))
                              (if (gkv-session? other-sess)
                                (let ((osh (gkv-session-last-spine-hash (:- other-sess gkv-session))))
                                  (lp (cdr ks) (if (> osh 0) (cons (cons other-sid osh) acc) acc)))
                                (lp (cdr ks) acc))))))))
                   ;; Live embedded `:gerbil-ascent` semi-naive Datalog analysis:
                   ;; cycle check, transitive causal invalidation, stratified-negation
                   ;; Tier-2 PIC independence gate, dead overrides & cross-session Spine peers.
                   (ascent-rep (c4-ascent-analyze-table
                                 (gkv-session-nodes sess) emit-ids mutated-ids
                                 spine-hash peer-spines
                                 gkv-node-stratum gkv-node-suffix?
                                 gkv-node-parents gkv-node-deps gkv-node-supersedes))
                   (_ (when (pair? (c4-ascent-analysis-cycle-nodes ascent-rep))
                        (atomic-fxbox-fetch-add! st.ascent-cycles-rej 1 (memory-order relaxed))
                        (error "Cyclic C4 context_graph rejected by live Ascent Datalog"
                               (c4-ascent-analysis-cycle-nodes ascent-rep))))
                   (inv-ids (c4-ascent-analysis-invalidated-nodes ascent-rep))
                   (pic-ids (c4-ascent-analysis-pic-eligible-nodes ascent-rep))
                   (ascent-deads (c4-ascent-analysis-dead-overrides ascent-rep))
                   (shared-peers (c4-ascent-analysis-shared-spine-peers ascent-rep))
                   (ascent-facts (c4-ascent-analysis-edb-fact-count ascent-rep))
                   (inv-tbl (let ((ht (make-hash-table)))
                              (for-each (lambda (x) (hash-put! ht x #t)) inv-ids)
                              ht))
                   (reused-pair
                    (if producer-contaminated?
                      (cons 0 0)
                      (let lp ((ps prev-segs) (ns segs) (cnt 0) (chars 0))
                        (if (and (pair? ps) (pair? ns)
                                 (let ((a (car ps)) (b (car ns)))
                                   (and (not (hash-get inv-tbl (gkv-seg-id a)))
                                        (string=? (gkv-seg-id a) (gkv-seg-id b))
                                        (= (gkv-seg-content-hash a) (gkv-seg-content-hash b))
                                        (string=? (gkv-seg-text a) (gkv-seg-text b)))))
                          (lp (cdr ps) (cdr ns) (fx+ cnt 1)
                              (fx+ chars (string-length (gkv-seg-text (car ns)))))
                          (cons cnt chars)))))
                   (reused-nodes (car reused-pair))
                   (reused-chars (cdr reused-pair))
                   (action
                    (cond
                     (producer-contaminated? "cold-prefill")
                     ((null? prev-segs) "cold-prefill")
                     ((and do-compact? (fx>= reused-nodes spine-len)) "tail-compaction")
                     ((pair? mutated-ids) "selective-rollback")
                     (did-rebase? "epoch-rebase")
                     ((fx= reused-nodes (length prev-segs)) "prefix-append")
                     ((fx>= reused-nodes spine-len) "partial-prefix-reuse")
                     (else "cold-prefill")))
                   (spine-preserved?
                    (and (not producer-contaminated?)
                         (pair? prev-segs)
                         (fx> spine-len 0)
                         (fx>= reused-nodes spine-len)
                         (= spine-hash prev-spine-hash)))
                   (cartridge-spine-key
                    (string-append scope-key "|spine:" (number->string spine-hash)))
                   (full-body (apply string-append (map gkv-seg-text segs)))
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
                            (let ((ph (c4-fnv1a-64-string (string-append scope-key "|"
                                                                         (substring full-body 0 next-pos)))))
                              (lp nxt next-pos next-cnt
                                  (cons (hash ("stratum" st-i) ("node_count" next-cnt)
                                              ("char_len" next-pos) ("hash" ph))
                                        acc)))
                            (lp nxt next-pos next-cnt acc))))))
                   (prompt-str (if (fx> (string-length task-suffix) 0)
                                 (string-append full-body task-suffix)
                                 full-body))
                   (total-chars (string-length prompt-str))
                   (char-reuse-pct (if (fx> total-chars 0)
                                     (/ (* 100.0 (exact->inexact reused-chars))
                                        (exact->inexact total-chars))
                                     0.0)))
              (set! (gkv-session-last-segs sess) segs)
              (set! (gkv-session-last-spine sess) spine-len)
              (set! (gkv-session-last-spine-hash sess) spine-hash)
              (set! (gkv-session-last-epoch-id sess) live-epoch-id)
              (set! (gkv-session-last-producer-key sess) live-producer-key)
              (set! (gkv-session-last-gov sess) req-gov)
              (atomic-fxbox-fetch-add! st.total-execs 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! st.ascent-evals 1 (memory-order relaxed))
              (when (pair? pic-ids)
                (atomic-fxbox-fetch-add! st.ascent-pic-admitted (length pic-ids) (memory-order relaxed)))
              (when (pair? inv-ids)
                (atomic-fxbox-fetch-add! st.ascent-invalidated (length inv-ids) (memory-order relaxed)))
              (when (pair? shared-peers)
                (atomic-fxbox-fetch-add! st.ascent-shared-spines (length shared-peers) (memory-order relaxed)))
              (cond
               ((string=? action "prefix-append") (atomic-fxbox-fetch-add! st.prefix-appends 1 (memory-order relaxed)))
               ((string=? action "tail-compaction") (atomic-fxbox-fetch-add! st.tail-compactions 1 (memory-order relaxed)))
               ((string=? action "selective-rollback") (atomic-fxbox-fetch-add! st.selective-rollbacks 1 (memory-order relaxed)))
               ((string=? action "epoch-rebase") (atomic-fxbox-fetch-add! st.epoch-rebases 1 (memory-order relaxed)))
               (else (atomic-fxbox-fetch-add! st.cold-prefills 1 (memory-order relaxed))))
              (cons
                prompt-str
                (hash ("session_id" sid)
                      ("wire_format" wire-fmt)
                      ("transition_action" action)
                      ("epoch_id" live-epoch-id)
                      ("producer_key" live-producer-key)
                      ("producer_contaminated" producer-contaminated?)
                      ("kv_prefix_admission"
                       (hash ("kind" "agentic-ai-lab.ai-agentic-context.kv-prefix-decision.v1")
                             ("reuse_admitted" kv-admit?)
                             ("reason" kv-admit-reason)
                             ("domain" (kv-scope-domain req-gov))
                             ("principal" (kv-scope-principal req-gov))
                             ("restriction_digest" (kv-scope-restriction-digest req-gov))))
                      ("fact_triggered_invalidations" fact-hits)
                      ("c4_order" emit-ids)
                      ("spine_len" spine-len)
                      ("spine_hash" spine-hash)
                      ("spine_char_len" (string-length spine-text))
                      ("spine_preserved" spine-preserved?)
                      ("cartridge_spine_key" cartridge-spine-key)
                      ("stratum_prefixes" stratum-prefixes)
                      ("live_nodes" (length emit-ids))
                      ("session_table_nodes" (hash-length (gkv-session-nodes sess)))
                      ("prefix_hit_nodes" reused-nodes)
                      ("prefix_reused_chars" reused-chars)
                      ("prefix_total_chars" total-chars)
                      ("prefix_char_reuse_pct" char-reuse-pct)
                      ("compacted_dropped_nodes" dropped-tail)
                      ("session_compaction_count" (gkv-session-compaction-count sess))
                      ("dead_overrides_before" dead-before)
                      ("epoch_rebased" did-rebase?)
                      ("session_rebase_count" (gkv-session-rebase-count sess))
                      ("invalidated_nodes" inv-ids)
                      ("stale_poison_free" #t)
                      ("pic_eligible_nodes" pic-ids)
                      ("ascent_datalog"
                       (hash ("engine" "gerbil-ascent-semi-naive")
                             ("edb_facts" ascent-facts)
                             ("cycle_free" #t)
                             ("invalidated_count" (length inv-ids))
                             ("pic_eligible_count" (length pic-ids))
                             ("dead_override_nodes" ascent-deads)
                             ("shared_spine_peers" shared-peers)))
                      ("emmu_kv_defuse_refresh"
                       (let ((du (delc-record-defuse-cone-refresh! (length emit-ids) (length inv-ids))))
                         (using (d du :- delc-defuse-cone-plan)
                           (hash ("action" (symbol->string d.action))
                                 ("total_nodes" d.total-nodes)
                                 ("invalidated_nodes" d.invalidated-nodes)
                                 ("preserved_nodes" d.preserved-nodes)
                                 ("refresh_bps" d.refresh-bps)))))
                      ("rendered_chars" total-chars)))))))
              sess)))
        (let lp ()
          (let ((cur (atomic-box-ref st.session-keys (memory-order acquire))))
            (unless (member sid cur)
              (unless (eq? (atomic-box-compare-and-swap! st.session-keys cur (cons sid cur)
                                                         (memory-order acquire-release))
                           cur)
                (lp)))))
        (values (car res-pair) (cdr res-pair))))))

(def (graph-kv-store-stats (store : graph-kv-store))
  (using (st store :- graph-kv-store)
    (let ((n-sess (concurrent-table-size (:- (struct-atomic-ref graph-kv-store st sessions acquire) ConcurrentTable))))
      (hash ("active_graph_sessions" n-sess)
            ("total_graph_execs" (atomic-fxbox-ref st.total-execs (memory-order acquire)))
            ("prefix_appends" (atomic-fxbox-ref st.prefix-appends (memory-order acquire)))
            ("tail_compactions" (atomic-fxbox-ref st.tail-compactions (memory-order acquire)))
            ("selective_rollbacks" (atomic-fxbox-ref st.selective-rollbacks (memory-order acquire)))
            ("epoch_rebases" (atomic-fxbox-ref st.epoch-rebases (memory-order acquire)))
            ("cold_prefills" (atomic-fxbox-ref st.cold-prefills (memory-order acquire)))
            ("ascent_datalog_evals" (atomic-fxbox-ref st.ascent-evals (memory-order acquire)))
            ("ascent_pic_admitted_total" (atomic-fxbox-ref st.ascent-pic-admitted (memory-order acquire)))
            ("ascent_invalidated_total" (atomic-fxbox-ref st.ascent-invalidated (memory-order acquire)))
            ("ascent_shared_spine_hits" (atomic-fxbox-ref st.ascent-shared-spines (memory-order acquire)))
            ("ascent_cycles_rejected" (atomic-fxbox-ref st.ascent-cycles-rej (memory-order acquire)))
            ("ascent_memo" (c4-ascent-memo-stats))
            ("emmu_kv_defuse_refresh" (delc-defuse-cone-refresh-stats))))))

(def (graph-kv-store-clear! (store : graph-kv-store))
  => :void
  (using (st store :- graph-kv-store)
    (struct-atomic-set! graph-kv-store st sessions (make-concurrent-table 64 equal? equal?-hash) release)
    (atomic-box-set! st.session-keys '() (memory-order release)))
  (void))

(defstruct %graph-kv-session-adapter () final: #t)

(defmethod {json-value? %graph-kv-session-adapter}
  (lambda (_self x) (gkv-json-value? x)))
(defmethod {create-store %graph-kv-session-adapter}
  (lambda (_self) (create-graph-kv-store)))
(defmethod {compile-request! %graph-kv-session-adapter}
  (lambda (_self store obj live-epoch-id live-producer-key)
    (graph-kv-compile-request! store obj live-epoch-id live-producer-key)))
(defmethod {store-stats %graph-kv-session-adapter}
  (lambda (_self store) (graph-kv-store-stats store)))
(defmethod {store-clear! %graph-kv-session-adapter}
  (lambda (_self store) (graph-kv-store-clear! store)))

(def (make-graph-kv-session-iface)
  (GraphKvSessionIface (make-%graph-kv-session-adapter)))
