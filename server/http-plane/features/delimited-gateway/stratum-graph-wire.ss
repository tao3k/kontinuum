;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live IDWR Stratum-Graph C4 Causal-Cone & DReD Wire Compiler
;;; (`server/http-plane/features/delimited-gateway/stratum-graph-wire.ss`):
;;;   Bridges Kontinuum's pure single-source Stratum-Graph KV core
;;;   (`compiler/stratum-graph-kv/core.ss`) and C4 Agent Compaction &
;;;   Volatile-Header Shield (`compiler/stratum-graph-kv/agent-shield.ss`)
;;;   directly into IDWR's `/v1/chat/completions` gateway (`turns-wire`):
;;;     1. Non-prefix `context_graph` compilation: computes DReD transitive
;;;        defeat closure (`c4-transitive-invalidated-ids`), linearizes ONLY
;;;        the surviving causal cone via `:gerbil/runtime/c3` C4 MRO
;;;        (`c4-linearize-node-table`, immutable ancestors first), enforces
;;;        SSOT `stratum-graph-cone-admissible?` (`0%` DReD bleed), and emits
;;;        canonical stratum turns feeding `slot-spine-slab-ledger` (`0 B` GPU)
;;;        and `CertifiedSuper32` hardware `anchor_mask`.
;;;     2. Standard OpenAI `messages[]` C4 Agent Shield: when `agent_shield`
;;;        or volatile `<env>`/`<git_status>`/`<system-reminder>` /
;;;        `cache_control: ephemeral` hints are present, stratifies messages
;;;        into 4 immutable-first C4 strata (`agent-shield-stratify-messages` +
;;;        `agent-shield-render-stratified`) so volatile header churn NEVER
;;;        busts live KV+GDN cache.
;;;     3. Zero-overhead untouched pass-through for plain OpenAI `messages[]`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO raw boxes.

(import :std/sync/atomic
        :tao3k/kontinuum/compiler/stratum-graph-kv/core
        :tao3k/kontinuum/compiler/stratum-graph-kv/agent-shield
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 stratum-graph-cone-admissible?
                 agent-shield-turns-projection-admissible?))

(export
  +idwr-max-context-graph-nodes+
  idwr-stratum-graph-wire-format-known?
  idwr-stratum-graph-wire-sealed?
  idwr-compile-request-turns-wire!
  idwr-compile-request-turns-wire-with-defeats!
  idwr-stratum-graph-telemetry
  idwr-stratum-graph-fault-count
  reset-idwr-stratum-graph-stats!)

(declare (block) (standard-bindings) (extended-bindings))

(def +idwr-max-context-graph-nodes+ 256)
(def +idwr-turn-role-prefix+ (string (integer->char 1)))
(def +idwr-turn-role-suffix+ (string (integer->char 2)))
(def +sg-absent+ (gensym 'sg-absent))

;; Load-time immutable O(1) string LUT for supported C4 wire projection formats.
(def +idwr-valid-wire-formats+
  (let ((t (make-hash-table)))
    (hash-put! t "compact-canonical" #t)
    (hash-put! t "sorted-json" #t)
    (hash-put! t "canonical-sexpr" #t)
    t))

(def (idwr-stratum-graph-wire-format-known? fmt) => :boolean
  (and (string? fmt) (hash-key? +idwr-valid-wire-formats+ fmt)))

(def (idwr-stratum-graph-wire-sealed?) => :boolean
  (and (fx= +idwr-max-context-graph-nodes+ 256)
       (fx= (hash-length +idwr-valid-wire-formats+) 3)
       (fx= (string-length +idwr-turn-role-prefix+) 1)
       (fx= (string-length +idwr-turn-role-suffix+) 1)))

(def %sg-graph-cones        (make-atomic-fxbox 0))
(def %sg-dred-defeated      (make-atomic-fxbox 0))
(def %sg-dred-rejects       (make-atomic-fxbox 0))
(def %sg-shielded-reqs      (make-atomic-fxbox 0))
(def %sg-vol-relocated      (make-atomic-fxbox 0))
(def %sg-late-sys-relocated (make-atomic-fxbox 0))
(def %sg-compactions        (make-atomic-fxbox 0))
(def %sg-faults             (make-atomic-fxbox 0))

(def (idwr-stratum-graph-fault-count) => :fixnum
  (atomic-fxbox-ref %sg-faults (memory-order acquire)))

(def (reset-idwr-stratum-graph-stats!) => :void
  (atomic-fxbox-set! %sg-graph-cones        0 (memory-order release))
  (atomic-fxbox-set! %sg-dred-defeated      0 (memory-order release))
  (atomic-fxbox-set! %sg-dred-rejects       0 (memory-order release))
  (atomic-fxbox-set! %sg-shielded-reqs      0 (memory-order release))
  (atomic-fxbox-set! %sg-vol-relocated      0 (memory-order release))
  (atomic-fxbox-set! %sg-late-sys-relocated 0 (memory-order release))
  (atomic-fxbox-set! %sg-compactions        0 (memory-order release))
  (atomic-fxbox-set! %sg-faults             0 (memory-order release))
  (void))

(def (idwr-stratum-graph-telemetry)
  (hash ("graph_cones_compiled"      (atomic-fxbox-ref %sg-graph-cones        (memory-order acquire)))
        ("dred_nodes_defeated"       (atomic-fxbox-ref %sg-dred-defeated      (memory-order acquire)))
        ("dred_cone_rejects"         (atomic-fxbox-ref %sg-dred-rejects       (memory-order acquire)))
        ("shielded_requests"         (atomic-fxbox-ref %sg-shielded-reqs      (memory-order acquire)))
        ("volatile_blocks_relocated" (atomic-fxbox-ref %sg-vol-relocated      (memory-order acquire)))
        ("late_sys_relocated"        (atomic-fxbox-ref %sg-late-sys-relocated (memory-order acquire)))
        ("compactions_shielded"      (atomic-fxbox-ref %sg-compactions        (memory-order acquire)))
        ("faults"                    (atomic-fxbox-ref %sg-faults             (memory-order acquire)))))

(defstruct %sg-node
  ((id         : :string)
   (stratum    : :fixnum)
   (epoch      : :fixnum)
   (version    : :fixnum)
   (parents    : :list)
   (deps       : :list)
   supersedes
   (suffix?    : :boolean)
   (role       : :string)
   payload
   (hash       : :integer))
  transparent: #t
  final: #t)

;; Single-probe hash field extractors avoiding redundant `hash-key?` + `hash-get`.
(def (%opt-str obj (k : :string) (defv : :string)) => :string
  (if (hash-table? obj)
    (let ((v (hash-ref obj k +sg-absent+)))
      (if (string? v) v defv))
    defv))

(def (%opt-str-list obj (k : :string)) => :list
  (if (hash-table? obj)
    (let ((v (hash-ref obj k +sg-absent+)))
      (if (list? v)
        (let lp ((xs v) (acc '()))
          (if (null? xs)
            (reverse acc)
            (let ((item (car xs)))
              (lp (cdr xs)
                  (if (and (string? item) (fx> (string-length item) 0))
                    (cons item acc)
                    acc)))))
        '()))
    '()))

(def (%opt-fx obj (k : :string) (defv : :fixnum)) => :fixnum
  (if (hash-table? obj)
    (let ((v (hash-ref obj k +sg-absent+)))
      (if (and (fixnum? v) (fx>= v 0)) v defv))
    defv))

(def (%opt-bool obj (k : :string) (defv : :boolean)) => :boolean
  (if (hash-table? obj)
    (let ((v (hash-ref obj k +sg-absent+)))
      (if (boolean? v) v defv))
    defv))

;; Single-pass output-string wire serializer avoiding O(N) intermediate string allocations.
(def (%plain-messages->turns-wire (msgs : :list) (fallback-body : :string)) => :string
  (if (null? msgs)
    fallback-body
    (let ((out (open-output-string)))
      (let lp ((ms msgs))
        (if (null? ms)
          (let ((s (get-output-string out)))
            (if (fx> (string-length s) 0) s fallback-body))
          (let* ((m (car ms))
                 (role (if (hash-table? m) (%opt-str m "role" "user") "user"))
                 (content (if (hash-table? m) (%opt-str m "content" "") "")))
            (write-string +idwr-turn-role-prefix+ out)
            (write-string role out)
            (write-string +idwr-turn-role-suffix+ out)
            (write-string content out)
            (lp (cdr ms))))))))

(def (%append-query-turns (prefix-wire : :string) req) => :string
  (if (not (hash-table? req))
    prefix-wire
    (let ((msgs (hash-ref req "messages" +sg-absent+))
          (pmpt (hash-ref req "prompt" +sg-absent+)))
      (cond
       ((and (list? msgs) (pair? msgs))
        (string-append prefix-wire (%plain-messages->turns-wire msgs "")))
       ((and (string? pmpt) (fx> (string-length pmpt) 0))
        (string-append prefix-wire +idwr-turn-role-prefix+ "user" +idwr-turn-role-suffix+ pmpt))
       (else prefix-wire)))))

(def (%parse-graph-node raw)
  (and (hash-table? raw)
       (let ((id (%opt-str raw "id" "")))
         (and (fx> (string-length id) 0)
              (let* ((stratum    (%opt-fx raw "stratum" 1))
                     (epoch      (%opt-fx raw "epoch" 0))
                     (version    (fxmax 1 (%opt-fx raw "version" 1)))
                     (parents    (%opt-str-list raw "parents"))
                     (deps       (%opt-str-list raw "deps"))
                     (sup-raw    (hash-ref raw "supersedes" +sg-absent+))
                     (supersedes (and (string? sup-raw) (fx> (string-length sup-raw) 0) sup-raw))
                     (suffix?    (%opt-bool raw "suffix" (fx= stratum 0)))
                     (role       (%opt-str raw "role" (if (fx= stratum 0) "system" "user")))
                     (p-raw      (hash-ref raw "payload" +sg-absent+))
                     (payload    (if (not (eq? p-raw +sg-absent+))
                                   p-raw
                                   (let ((c-raw (hash-ref raw "content" +sg-absent+)))
                                     (if (eq? c-raw +sg-absent+) "" c-raw))))
                     (h          (c4-fnv1a-64-string
                                   (string-append id ":" (number->string version) ":"
                                                  (c4-sexpr->canonical-string payload)))))
                (make-%sg-node id stratum epoch version parents deps supersedes suffix? role payload h))))))

(def (%compile-context-graph! req cg)
  (let* ((root-id   (%opt-str cg "root_id" ""))
         (wf        (%opt-str cg "wire_format" "compact-canonical"))
         (ns-raw    (hash-ref cg "nodes" +sg-absent+))
         (raw-nodes (if (list? ns-raw) ns-raw '()))
         (node-count (length raw-nodes)))
    (cond
     ((not (idwr-stratum-graph-wire-format-known? wf))
      (atomic-fxbox-fetch-add! %sg-dred-rejects 1 (memory-order acquire-release))
      (values #f "" '() "invalid-wire-format" "unsupported wire_format in context_graph"))
     ((or (not (list? ns-raw))
          (fx= node-count 0)
          (fx> node-count +idwr-max-context-graph-nodes+))
      (atomic-fxbox-fetch-add! %sg-dred-rejects 1 (memory-order acquire-release))
      (values #f "" '() "invalid-context-graph"
              "context_graph nodes missing, empty, or exceeds max node bound"))
     (else
      (let* ((drop-ids   (append (%opt-str-list cg "compact_drop_ids")
                                 (%opt-str-list cg "defeated_ids")))
             (all-tbl    (make-hash-table))
             (parse-bad? #f)
             (dup-id?    #f))
        (for-each
          (lambda (rn)
            (let ((nd (%parse-graph-node rn)))
              (cond
               ((not nd) (set! parse-bad? #t))
               ((hash-key? all-tbl (%sg-node-id nd)) (set! dup-id? #t))
               (else (hash-put! all-tbl (%sg-node-id nd) nd)))))
          raw-nodes)
        (if (or parse-bad? dup-id? (fx= (string-length root-id) 0) (not (hash-get all-tbl root-id)))
          (begin
            (atomic-fxbox-fetch-add! %sg-dred-rejects 1 (memory-order acquire-release))
            (values #f "" '() "invalid-context-graph"
                    (if dup-id?
                      "duplicate node id in context_graph"
                      "root_id missing or malformed node in context_graph")))
          ;; 1. DReD transitive defeat closure across epistemic `deps` and `supersedes`.
          (let* ((dred-ids (if (null? drop-ids)
                             '()
                             (c4-transitive-invalidated-ids
                               all-tbl drop-ids
                               %sg-node-deps
                               %sg-node-supersedes)))
                 (dred-ht  (make-hash-table)))
            (for-each (lambda (did) (hash-put! dred-ht did #t)) dred-ids)
            (when (pair? dred-ids)
              (atomic-fxbox-fetch-add! %sg-dred-defeated (length dred-ids) (memory-order acquire-release)))
            (if (hash-get dred-ht root-id)
              (begin
                (atomic-fxbox-fetch-add! %sg-dred-rejects 1 (memory-order acquire-release))
                (values #f "" dred-ids "dred-cone-empty" "context_graph root_id was defeated by DReD"))
              ;; 2. Build surviving node table while checking missing parent references.
              (let ((surv-tbl (make-hash-table))
                    (miss?    #f)
                    (cyc?     #f))
                (hash-for-each
                  (lambda (nid nd)
                    (unless (hash-get dred-ht nid)
                      (let ((live-ps (let lp ((ps (%sg-node-parents nd)) (acc '()))
                                       (if (null? ps)
                                         (reverse acc)
                                         (let ((p (car ps)))
                                           (cond
                                            ((not (hash-get all-tbl p)) (set! miss? #t) (lp (cdr ps) acc))
                                            ((hash-get dred-ht p) (lp (cdr ps) acc))
                                            (else (lp (cdr ps) (cons p acc)))))))))
                        (hash-put! surv-tbl nid
                          (make-%sg-node (%sg-node-id nd) (%sg-node-stratum nd) (%sg-node-epoch nd)
                                         (%sg-node-version nd) live-ps (%sg-node-deps nd)
                                         (%sg-node-supersedes nd) (%sg-node-suffix? nd)
                                         (%sg-node-role nd) (%sg-node-payload nd) (%sg-node-hash nd))))))
                  all-tbl)
                (let ((mro (if miss?
                             '()
                             (with-catch
                               (lambda (_e)
                                 (atomic-fxbox-fetch-add! %sg-faults 1 (memory-order acquire-release))
                                 (set! cyc? #t)
                                 '())
                               (lambda ()
                                 (c4-linearize-node-table
                                   surv-tbl root-id
                                   %sg-node-id %sg-node-stratum %sg-node-epoch %sg-node-hash
                                   %sg-node-suffix? %sg-node-parents))))))
                  (let* ((cone-ids (reverse mro))
                         (def-in   (let lp ((xs cone-ids) (k 0))
                                     (if (null? xs) k
                                       (lp (cdr xs) (if (hash-get dred-ht (car xs)) (fx+ k 1) k)))))
                         (ok?      (stratum-graph-cone-admissible?
                                     node-count +idwr-max-context-graph-nodes+ cyc? miss?
                                     (length cone-ids) def-in)))
                    (if (not ok?)
                      (begin
                        (atomic-fxbox-fetch-add! %sg-dred-rejects 1 (memory-order acquire-release))
                        (values #f "" dred-ids "invalid-context-graph"
                                (if cyc? "cycle detected in context_graph"
                                  "context_graph failed C4/DReD admissibility")))
                      (let ((out (open-output-string)))
                        (for-each
                          (lambda (cid)
                            (let* ((nd  (hash-get surv-tbl cid))
                                   (txt (c4-render-node-wire-fields
                                          (%sg-node-id nd) (%sg-node-version nd)
                                          (%sg-node-supersedes nd) (%sg-node-payload nd) wf)))
                              (write-string +idwr-turn-role-prefix+ out)
                              (write-string (%sg-node-role nd) out)
                              (write-string +idwr-turn-role-suffix+ out)
                              (write-string txt out)))
                          cone-ids)
                        (let ((full-wire (%append-query-turns (get-output-string out) req)))
                          (atomic-fxbox-fetch-add! %sg-graph-cones 1 (memory-order acquire-release))
                          (values #t full-wire dred-ids "" "")))))))))))))))

(def (%compile-shielded-messages! req (msgs : :list) (fallback-body : :string))
  (let* ((reloc?  (agent-shield-option-bool req "relocate_volatile" #t))
         (comp?   (agent-shield-option-bool req "preserve_compaction" #t))
         (plan    (agent-shield-stratify-messages msgs reloc? comp?))
         (vol-n   (shield-plan-relocated-volatile-count plan))
         (lsys-n  (shield-plan-relocated-late-sys-count plan))
         (cmp-hit (shield-plan-compaction-detected? plan)))
    (let-values (((wire _s0 _s1 _s2 spine-len)
                  (agent-shield-render-stratified
                    plan #f "" +idwr-turn-role-prefix+ +idwr-turn-role-suffix+ "" "tool" "" "")))
      (if (agent-shield-turns-projection-admissible?
            #t (length msgs) (string-length wire) spine-len vol-n lsys-n)
        (begin
          (atomic-fxbox-fetch-add! %sg-shielded-reqs 1 (memory-order acquire-release))
          (when (fx> vol-n 0)
            (atomic-fxbox-fetch-add! %sg-vol-relocated vol-n (memory-order acquire-release)))
          (when (fx> lsys-n 0)
            (atomic-fxbox-fetch-add! %sg-late-sys-relocated lsys-n (memory-order acquire-release)))
          (when cmp-hit
            (atomic-fxbox-fetch-add! %sg-compactions 1 (memory-order acquire-release)))
          (values #t wire "" ""))
        (values #t (%plain-messages->turns-wire msgs fallback-body) "" "")))))

;; Unified live IDWR request-to-`turns-wire` compiler returning transitive DReD defeated IDs
;; for surgical per-cone L0 Epistemic TLB revocation (`0%` stale bleed, `0%` collateral).
;; Returns `(values ok? turns-wire dred-ids err-code err-detail)`.
(def (idwr-compile-request-turns-wire-with-defeats! req (fallback-body : :string))
  (if (not (hash-table? req))
    (values #t fallback-body '() "" "")
    (let ((cg (hash-ref req "context_graph" +sg-absent+)))
      (if (hash-table? cg)
        (%compile-context-graph! req cg)
        (let ((msgs (hash-ref req "messages" +sg-absent+)))
          (if (and (list? msgs) (pair? msgs))
            (if (agent-shield-active-for-obj? req #f)
              (let-values (((ok? wire ec ed) (%compile-shielded-messages! req msgs fallback-body)))
                (values ok? wire '() ec ed))
              (values #t (%plain-messages->turns-wire msgs fallback-body) '() "" ""))
            (let ((pmpt (hash-ref req "prompt" +sg-absent+)))
              (if (string? pmpt)
                (values #t pmpt '() "" "")
                (values #t fallback-body '() "" "")))))))))

(def (idwr-compile-request-turns-wire! req (fallback-body : :string))
  (let-values (((ok? wire _dreds ec ed) (idwr-compile-request-turns-wire-with-defeats! req fallback-body)))
    (values ok? wire ec ed)))
