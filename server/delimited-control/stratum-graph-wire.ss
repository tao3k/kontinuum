;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live IDWR Stratum-Graph C4 Causal-Cone & DReD Wire Compiler
;;; (`server/delimited-control/stratum-graph-wire.ss`):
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
  idwr-compile-request-turns-wire!
  idwr-compile-request-turns-wire-with-defeats!
  idwr-stratum-graph-telemetry
  idwr-stratum-graph-fault-count
  reset-idwr-stratum-graph-stats!)

(def +idwr-max-context-graph-nodes+ 256)
(def +idwr-turn-role-prefix+ (string (integer->char 1)))
(def +idwr-turn-role-suffix+ (string (integer->char 2)))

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

(def (%opt-str obj (k : :string) (defv : :string)) => :string
  (let ((v (and (hash-table? obj) (hash-key? obj k) (hash-get obj k))))
    (if (string? v) v defv)))

(def (%opt-str-list obj (k : :string)) => :list
  (let ((v (and (hash-table? obj) (hash-key? obj k) (hash-get obj k))))
    (if (list? v)
      (let lp ((xs v) (acc '()))
        (if (null? xs)
          (reverse acc)
          (lp (cdr xs)
              (if (and (string? (car xs)) (fx> (string-length (car xs)) 0))
                (cons (car xs) acc)
                acc))))
      '())))

(def (%opt-fx obj (k : :string) (defv : :fixnum)) => :fixnum
  (let ((v (and (hash-table? obj) (hash-key? obj k) (hash-get obj k))))
    (if (and (fixnum? v) (fx>= v 0)) v defv)))

(def (%opt-bool obj (k : :string) (defv : :boolean)) => :boolean
  (let ((v (and (hash-table? obj) (hash-key? obj k) (hash-get obj k))))
    (if (boolean? v) v defv)))

(def (%plain-messages->turns-wire (msgs : :list) (fallback-body : :string)) => :string
  (let lp ((ms msgs) (acc '()))
    (if (null? ms)
      (let ((out (apply string-append (reverse acc))))
        (if (fx> (string-length out) 0) out fallback-body))
      (let* ((m (car ms))
             (role (if (hash-table? m) (%opt-str m "role" "user") "user"))
             (content (if (hash-table? m) (%opt-str m "content" "") "")))
        (lp (cdr ms)
            (cons (string-append +idwr-turn-role-prefix+ role
                                 +idwr-turn-role-suffix+ content)
                  acc))))))

(def (%append-query-turns (prefix-wire : :string) req) => :string
  (let ((msgs (and (hash-table? req) (hash-get req "messages")))
        (pmpt (and (hash-table? req) (hash-get req "prompt"))))
    (cond
     ((and (list? msgs) (pair? msgs))
      (string-append prefix-wire (%plain-messages->turns-wire msgs "")))
     ((and (string? pmpt) (fx> (string-length pmpt) 0))
      (string-append prefix-wire +idwr-turn-role-prefix+ "user" +idwr-turn-role-suffix+ pmpt))
     (else prefix-wire))))

(def (%parse-graph-node raw)
  (and (hash-table? raw)
       (let ((id (%opt-str raw "id" "")))
         (and (fx> (string-length id) 0)
              (let* ((stratum    (%opt-fx raw "stratum" 1))
                     (epoch      (%opt-fx raw "epoch" 0))
                     (version    (fxmax 1 (%opt-fx raw "version" 1)))
                     (parents    (%opt-str-list raw "parents"))
                     (deps       (%opt-str-list raw "deps"))
                     (sup-raw    (and (hash-key? raw "supersedes") (hash-get raw "supersedes")))
                     (supersedes (and (string? sup-raw) (fx> (string-length sup-raw) 0) sup-raw))
                     (suffix?    (%opt-bool raw "suffix" (fx= stratum 0)))
                     (role       (%opt-str raw "role" (if (fx= stratum 0) "system" "user")))
                     (payload    (cond
                                  ((hash-key? raw "payload") (hash-get raw "payload"))
                                  ((hash-key? raw "content") (hash-get raw "content"))
                                  (else "")))
                     (h          (c4-fnv1a-64-string
                                   (string-append id ":" (number->string version) ":"
                                                  (c4-sexpr->canonical-string payload)))))
                (make-%sg-node id stratum epoch version parents deps supersedes suffix? role payload h))))))

(def (%compile-context-graph! req cg)
  (let* ((root-id    (%opt-str cg "root_id" ""))
         (wf         (%opt-str cg "wire_format" "compact-canonical"))
         (raw-nodes  (let ((ns (and (hash-key? cg "nodes") (hash-get cg "nodes"))))
                       (if (list? ns) ns '())))
         (node-count (length raw-nodes))
         (drop-ids   (append (%opt-str-list cg "compact_drop_ids")
                             (%opt-str-list cg "defeated_ids")))
         (all-tbl    (make-hash-table))
         (parse-bad? #f))
    (for-each
      (lambda (rn)
        (let ((nd (%parse-graph-node rn)))
          (if nd
            (hash-put! all-tbl (%sg-node-id nd) nd)
            (set! parse-bad? #t))))
      raw-nodes)
    (if (or parse-bad? (fx= (string-length root-id) 0) (not (hash-get all-tbl root-id)))
      (begin
        (atomic-fxbox-fetch-add! %sg-dred-rejects 1 (memory-order acquire-release))
        (values #f "" '() "invalid-context-graph" "root_id missing or malformed node in context_graph"))
      ;; 1. DReD transitive defeat closure across epistemic `deps` and `supersedes`.
      ;;    Nodes listing a defeated node in `deps` (or `supersedes`) are transitively
      ;;    defeated (`0%` DReD bleed); structural `parents` of surviving focus roots
      ;;    cleanly prune defeated branches while preserving surviving ancestor strata.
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
          ;; 2. Build surviving node table (filtering defeated parents from non-defeated nodes
          ;;    only when explicitly dropped as optional peers; parents in `deps` already propagated
          ;;    transitively into `dred-ht` above!).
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
                  (let* ((wire-parts
                           (map (lambda (cid)
                                  (let* ((nd  (hash-get surv-tbl cid))
                                         (txt (c4-render-node-wire-fields
                                                (%sg-node-id nd) (%sg-node-version nd)
                                                (%sg-node-supersedes nd) (%sg-node-payload nd) wf)))
                                    (string-append +idwr-turn-role-prefix+ (%sg-node-role nd)
                                                   +idwr-turn-role-suffix+ txt)))
                                cone-ids))
                         (full-wire (%append-query-turns (apply string-append wire-parts) req)))
                    (atomic-fxbox-fetch-add! %sg-graph-cones 1 (memory-order acquire-release))
                    (values #t full-wire dred-ids "" "")))))))))))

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
  (cond
   ((and (hash-table? req) (hash-table? (hash-get req "context_graph")))
    (%compile-context-graph! req (hash-get req "context_graph")))
   ((and (hash-table? req) (list? (hash-get req "messages")) (pair? (hash-get req "messages")))
    (let ((msgs (hash-get req "messages")))
      (if (agent-shield-active-for-obj? req #f)
        (let-values (((ok? wire ec ed) (%compile-shielded-messages! req msgs fallback-body)))
          (values ok? wire '() ec ed))
        (values #t (%plain-messages->turns-wire msgs fallback-body) '() "" ""))))
   ((and (hash-table? req) (string? (hash-get req "prompt")))
    (values #t (hash-get req "prompt") '() "" ""))
   (else
    (values #t fallback-body '() "" ""))))

(def (idwr-compile-request-turns-wire! req (fallback-body : :string))
  (let-values (((ok? wire _dreds ec ed) (idwr-compile-request-turns-wire-with-defeats! req fallback-body)))
    (values ok? wire ec ed)))
