;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live POO-lowered AOT Embedded `:gerbil-ascent` Semi-Naive Datalog Engine for C4
;;; Graph-KV Compilation (`compiler/stratum-graph-kv/ascent-engine.ss`):
;;;   Wires declarative Datalog relational analysis directly into live
;;;   `server/graph-kv-serve.ss` (`kontinuum-serve`) via compiled AOT lowering
;;;   dependencies:
;;;     1. Transitive parent reachability & cycle detection (`cycle_node`)
;;;     2. Certified transitive causal invalidation cut (`invalidated`)
;;;     3. Stratified-negation Tier-2 PIC causal-independence gate (`pic_eligible`)
;;;     4. Active-view dead `supersedes` detection (`dead_override`)
;;;     5. Cross-session content-addressed Spine COW peer discovery (`shared_spine_peer`)
;;; Typed AOT hot-path module (consumes POO-lowered snapshots), zero untyped wildcards.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :gerbil-ascent/program/api
        :tao3k/kontinuum/compiler/stratum-graph-kv/core)

(export (struct-out c4-ascent-analysis)
        c4-ascent-analyze-table
        c4-ascent-memo-stats
        c4-ascent-memo-reset!)

(defstruct c4-ascent-analysis
  ((cycle-nodes        : :list)
   (invalidated-nodes  : :list)
   (pic-eligible-nodes : :list)
   (dead-overrides     : :list)
   (shared-spine-peers : :list)
   (edb-fact-count     : :fixnum))
  final: #t)

(def (%make-c4-datalog-program)
  (relational-program
   ;; Base EDB relations
   (relation node_meta (nid stratum is_suffix) '())
   (relation parent_edge (child parent) '())
   (relation dep_edge (node dep) '())
   (relation supersedes_edge (newer older) '())
   (relation mutated_node (nid) '())
   (relation view_member (nid) '())
   (relation session_spine (sid spine_hash) '())

   ;; Derived IDB relations
   (relation ancestor (child anc))
   (relation causal_reach (src dst))
   (relation supersedes_trans (newer older))
   (relation cycle_node (nid))
   (relation invalidated (nid))
   (relation coupled (nid))
   (relation pic_eligible (nid))
   (relation dead_override (nid))
   (relation shared_spine_peer (sid))

   ;; 1. Transitive causal reachability & fail-closed cycle detection
   ;;    Covers parent_edge, dep_edge, and supersedes_edge cycles.
   (rule (ancestor ?c ?p)
     (parent_edge ?c ?p))
   (rule (ancestor ?c ?a)
     (parent_edge ?c ?m)
     (ancestor ?m ?a))
   (rule (causal_reach ?a ?b) (parent_edge ?a ?b))
   (rule (causal_reach ?a ?b) (dep_edge ?a ?b))
   (rule (causal_reach ?a ?b) (supersedes_edge ?a ?b))
   (rule (causal_reach ?a ?c)
     (causal_reach ?a ?b)
     (causal_reach ?b ?c))
   (rule (cycle_node ?n)
     (causal_reach ?n ?n))

   ;; 2. Certified transitive causal invalidation cut
   (rule (invalidated ?n)
     (mutated_node ?n))
   (rule (invalidated ?n)
     (dep_edge ?n ?d)
     (invalidated ?d))
   (rule (invalidated ?n)
     (supersedes_edge ?n ?old)
     (invalidated ?old))

   ;; 3. Stratified-negation Tier-2 PIC causal-independence gate
   (rule (coupled ?n) (dep_edge ?n ?d))
   (rule (coupled ?n) (dep_edge ?other ?n))
   (rule (coupled ?n) (supersedes_edge ?n ?old))
   (rule (coupled ?n) (supersedes_edge ?newer ?n))
   (rule (pic_eligible ?n)
     (view_member ?n)
     (node_meta ?n ?s 0)
     (where (< 2 ?s))
     (not (coupled ?n))
     (not (invalidated ?n)))

   ;; 4. Transitive active-view dead superseded override detection:
   ;;    catches v3 -> v2 -> v1 even when intermediate v2 is absent from view_member.
   (rule (supersedes_trans ?newer ?older)
     (supersedes_edge ?newer ?older))
   (rule (supersedes_trans ?newer ?older)
     (supersedes_edge ?newer ?mid)
     (supersedes_trans ?mid ?older))
   (rule (dead_override ?old)
     (view_member ?newer)
     (view_member ?old)
     (supersedes_trans ?newer ?old))

   ;; 5. Cross-session content-addressed Spine COW peer discovery
   ;;    Current session is encoded as sid=1; active peers are sid >= 2.
   (rule (shared_spine_peer ?other)
     (session_spine 1 ?sh)
     (session_spine ?other ?sh)
     (where (< 0 ?sh))
     (where (< 1 ?other)))

   (limits 2048 16384 65536)))

;; Lazily compile the 5-rule semi-naive Datalog program ONCE per process via
;; acquire/release atomic-box publication, and open per-call isolated sessions
;; under completion-fifo-gate protection so concurrent actors never race on lazy
;; POO slots of the shared program descriptor while Datalog evaluation runs off-gate.
(def %c4-datalog-gate (make-completion-fifo-gate 'c4-ascent-live-prog))
(def %c4-datalog-prog-box (make-atomic-box #f))

(def (%open-cached-c4-datalog-session)
  (with-completion-fifo-gate %c4-datalog-gate
    (let ((prog (or (atomic-box-ref %c4-datalog-prog-box (memory-order acquire))
                    (let ((p (%make-c4-datalog-program)))
                      (atomic-box-set! %c4-datalog-prog-box p (memory-order release))
                      p))))
      (relational-open-program-session prog))))

;; Bounded (64-entry) exact canonical-EDB memoization with wait-free immutable
;; snapshot hits, monotonic reset-epoch fencing against stale post-reset inserts,
;; and single-entry FIFO eviction eliminating full-table wipe cliffs.
(def +c4-memo-cap+ 64)
(def %c4-memo-gate (make-completion-fifo-gate 'c4-ascent-live-memo))
(defstruct %c4-memo-state
  (table
   (order : :list))
  final: #t)
(def %c4-memo-snap-box (make-atomic-box (%c4-memo-state (make-hash-table) '())))
(def %c4-memo-epoch (make-atomic-fxbox 0))
(def %c4-memo-hits (make-atomic-fxbox 0))
(def %c4-memo-misses (make-atomic-fxbox 0))

(def (%copy-memo-hash-with-fifo (src :~ hash-table?) (order : :list) (key : :string) (val : c4-ascent-analysis))
  (let ((dst (make-hash-table)))
    (hash-for-each (lambda (k v) (hash-put! dst k v)) src)
    (if (hash-key? dst key)
      (begin
        (hash-put! dst key val)
        (values dst order))
      (let* ((next-order
              (if (and (fx>= (hash-length dst) +c4-memo-cap+) (pair? order))
                (begin
                  (hash-remove! dst (car order))
                  (append (cdr order) (list key)))
                (append order (list key)))))
        (hash-put! dst key val)
        (values dst next-order)))))

(def (c4-ascent-memo-reset!)
  => :void
  (with-completion-fifo-gate %c4-memo-gate
    (atomic-fxbox-fetch-add! %c4-memo-epoch 1 (memory-order acquire-release))
    (atomic-box-set! %c4-memo-snap-box
                     (%c4-memo-state (make-hash-table) '())
                     (memory-order release))
    (atomic-fxbox-set! %c4-memo-hits 0 (memory-order release))
    (atomic-fxbox-set! %c4-memo-misses 0 (memory-order release)))
  (void))

(def (%canonical-unique-nonempty-ids (ids : :list) (label : :string))
  => :list
  (let ((seen (make-hash-table))
        (acc '()))
    (for-each
      (lambda (id)
        (let ((s (c4-id->canonical-str id)))
          (when (fx= (string-length s) 0)
            (error (string-append "c4-ascent-analyze-table: empty " label " id") id))
          (unless (hash-key? seen s)
            (hash-put! seen s #t)
            (set! acc (cons s acc)))))
      ids)
    (c4-stable-sort acc string<?)))

(def (c4-ascent-memo-stats)
  (hash ("memo_hits" (atomic-fxbox-ref %c4-memo-hits (memory-order acquire)))
        ("memo_misses" (atomic-fxbox-ref %c4-memo-misses (memory-order acquire)))))

(def (%len-tag (s : :string))
  => :string
  (string-append (number->string (string-length s)) "#" s))

(def (%join-strs (xs : :list) (sep : :string))
  => :string
  (if (null? xs)
    ""
    (call-with-output-string
      (lambda (p)
        (display (car xs) p)
        (for-each (lambda (s) (display sep p) (display s p)) (cdr xs))))))

(def (%build-ascent-canonical-edb-key (nodes-tbl :~ hash-table?)
                                      (emit-ids : :list)
                                      (mutated-ids : :list)
                                      (current-spine-hash : :integer)
                                      (active-session-spines : :list)
                                      (get-stratum : :procedure)
                                      (get-suffix? : :procedure)
                                      (get-parents : :procedure)
                                      (get-deps : :procedure)
                                      (get-supersedes : :procedure))
  => :string
  (when (< current-spine-hash 0)
    (error "c4-ascent-analyze-table: current-spine-hash must be non-negative" current-spine-hash))
  (let* ((node-keys
          (let ((acc '()))
            (hash-for-each
              (lambda (nid nd)
                (let* ((nid-s (c4-id->canonical-str nid))
                       (_nid  (when (fx= (string-length nid-s) 0)
                                (error "c4-ascent-analyze-table: empty node id" nid)))
                       (ns  (%len-tag nid-s))
                       (st  (get-stratum nd))
                       (_st (unless (and (fixnum? st) (fx>= st 0))
                              (error "c4-ascent-analyze-table: stratum must be a non-negative fixnum" st)))
                       (sf  (if (get-suffix? nd) "1" "0"))
                       (raw-ps (get-parents nd))
                       (_ps (unless (list? raw-ps)
                              (error "c4-ascent-analyze-table: parents must be a list" raw-ps)))
                       (raw-ds (get-deps nd))
                       (_ds (unless (list? raw-ds)
                              (error "c4-ascent-analyze-table: deps must be a list" raw-ds)))
                       (ps  (map %len-tag (%canonical-unique-nonempty-ids raw-ps "parent")))
                       (ds  (map %len-tag (%canonical-unique-nonempty-ids raw-ds "dep")))
                       (sup (let ((v (get-supersedes nd)))
                              (if (and (string? v) (fx> (string-length v) 0))
                                (%len-tag v)
                                "0#"))))
                  (set! acc (cons (string-append ns ":" (number->string st) ":" sf
                                                 ":p[" (%join-strs ps ",") "]"
                                                 ":d[" (%join-strs ds ",") "]"
                                                 ":s[" sup "]")
                                  acc))))
              nodes-tbl)
            (c4-stable-sort acc string<?)))
         (emits (map %len-tag (%canonical-unique-nonempty-ids emit-ids "emit")))
         (muts  (map %len-tag (%canonical-unique-nonempty-ids mutated-ids "mutated")))
         (peers
          (let ((acc '()))
            (for-each
              (lambda (sp)
                (when (pair? sp)
                  (let ((psid (c4-id->canonical-str (car sp)))
                        (psh  (cdr sp)))
                    (when (and (fx> (string-length psid) 0) (integer? psh) (> psh 0))
                      (set! acc (cons (string-append (%len-tag psid) "=" (number->string psh)) acc))))))
              active-session-spines)
            (c4-stable-sort acc string<?))))
    (string-append "N{" (%join-strs node-keys ";") "}"
                   "|E{" (%join-strs emits ",") "}"
                   "|M{" (%join-strs muts ",") "}"
                   "|H{" (number->string current-spine-hash) "}"
                   "|P{" (%join-strs peers ",") "}")))

;; Run embedded semi-naive `:gerbil-ascent` Datalog over a live C4 node table.
;; `active-session-spines` is an alist of `(peer-session-id . spine-hash)`.
(def (c4-ascent-analyze-table (nodes-tbl :~ hash-table?)
                              (emit-ids : :list)
                              (mutated-ids : :list)
                              (current-spine-hash : :integer)
                              (active-session-spines : :list)
                              (get-stratum : :procedure)
                              (get-suffix? : :procedure)
                              (get-parents : :procedure)
                              (get-deps : :procedure)
                              (get-supersedes : :procedure))
  => c4-ascent-analysis
  (let* ((memo-key (%build-ascent-canonical-edb-key
                     nodes-tbl emit-ids mutated-ids current-spine-hash active-session-spines
                     get-stratum get-suffix? get-parents get-deps get-supersedes))
          (obs-epoch (atomic-fxbox-ref %c4-memo-epoch (memory-order acquire)))
          (snap-st   (atomic-box-ref %c4-memo-snap-box (memory-order acquire)))
          (snap      (and (%c4-memo-state? snap-st) (%c4-memo-state-table snap-st)))
          (cached    (and (hash-table? snap)
                          (fx= obs-epoch (atomic-fxbox-ref %c4-memo-epoch (memory-order acquire)))
                          (hash-get snap memo-key))))
     (if (c4-ascent-analysis? cached)
       (begin
         (atomic-fxbox-fetch-add! %c4-memo-hits 1 (memory-order relaxed))
         cached)
       (begin
         (atomic-fxbox-fetch-add! %c4-memo-misses 1 (memory-order relaxed))
         (let* ((canon-emits (%canonical-unique-nonempty-ids emit-ids "emit"))
                (canon-muts  (%canonical-unique-nonempty-ids mutated-ids "mutated"))
                (id->num (make-hash-table))
         (num->id (make-hash-table))
         (next-num 1)
         (intern-id!
          (lambda (id)
            (let ((s (c4-id->canonical-str id)))
              (or (hash-get id->num s)
                  (let ((n next-num))
                    (set! next-num (fx+ n 1))
                    (hash-put! id->num s n)
                    (hash-put! num->id n s)
                    n)))))
         (num->peer (make-hash-table))
         (next-sid 2)
         (meta-rows '())
         (parent-rows '())
         (dep-rows '())
         (sup-rows '())
         (mut-rows '())
         (view-rows '())
         (spine-rows (if (> current-spine-hash 0)
                       (list (list 1 current-spine-hash))
                       '())))
    (hash-for-each
      (lambda (nid nd)
        (let ((ni (intern-id! nid))
              (st (:- (get-stratum nd) :fixnum))
              (sf (if (get-suffix? nd) 1 0))
              (ps (%canonical-unique-nonempty-ids (:- (get-parents nd) :list) "parent"))
              (ds (%canonical-unique-nonempty-ids (:- (get-deps nd) :list) "dep"))
              (sup (get-supersedes nd)))
          (set! meta-rows (cons (list ni st sf) meta-rows))
          (for-each (lambda (p) (set! parent-rows (cons (list ni (intern-id! p)) parent-rows))) ps)
          (for-each (lambda (d) (set! dep-rows (cons (list ni (intern-id! d)) dep-rows))) ds)
          (when (and (string? sup) (fx> (string-length sup) 0))
            (set! sup-rows (cons (list ni (intern-id! sup)) sup-rows)))))
      nodes-tbl)
    (for-each (lambda (eid) (set! view-rows (cons (list (intern-id! eid)) view-rows))) canon-emits)
    (for-each (lambda (mid) (set! mut-rows (cons (list (intern-id! mid)) mut-rows))) canon-muts)
    (for-each
      (lambda (sp)
        (when (pair? sp)
          (let ((psid (c4-id->canonical-str (car sp)))
                (psh (cdr sp)))
            (when (and (fx> (string-length psid) 0) (integer? psh) (> psh 0))
              (let ((sn next-sid))
                (set! next-sid (fx+ sn 1))
                (hash-put! num->peer sn psid)
                (set! spine-rows (cons (list sn psh) spine-rows)))))))
      active-session-spines)
    (let* ((edb-count (fx+ (length meta-rows) (length parent-rows) (length dep-rows)
                           (length sup-rows) (length mut-rows) (length view-rows)
                           (length spine-rows)))
           (sess (%open-cached-c4-datalog-session)))
      (relational-program-transaction!
        sess
        `((node_meta . ,meta-rows)
          (parent_edge . ,parent-rows)
          (dep_edge . ,dep-rows)
          (supersedes_edge . ,sup-rows)
          (mutated_node . ,mut-rows)
          (view_member . ,view-rows)
          (session_spine . ,spine-rows)))
      (let* ((res (relational-program-session-run sess))
             (decode-sorted
              (lambda (rel tbl)
                (let ((acc '()))
                  (for-each
                    (lambda (row)
                      (let ((v (hash-get tbl (car row))))
                        (when v (set! acc (cons v acc)))))
                    (relational-program-query res rel))
                  (c4-stable-sort acc string<?))))
             (cycles (decode-sorted 'cycle_node num->id))
             (invs   (decode-sorted 'invalidated num->id))
             (pics   (decode-sorted 'pic_eligible num->id))
             (deads  (decode-sorted 'dead_override num->id))
             (peers  (decode-sorted 'shared_spine_peer num->peer))
             (ans    (make-c4-ascent-analysis cycles invs pics deads peers edb-count)))
        (with-completion-fifo-gate %c4-memo-gate
          (when (fx= obs-epoch (atomic-fxbox-ref %c4-memo-epoch (memory-order acquire)))
            (let ((cur-st (:- (atomic-box-ref %c4-memo-snap-box (memory-order acquire))
                              %c4-memo-state)))
              (let-values (((next-tbl next-order)
                            (%copy-memo-hash-with-fifo
                              (%c4-memo-state-table cur-st)
                              (%c4-memo-state-order cur-st)
                              memo-key ans)))
                (atomic-box-set! %c4-memo-snap-box
                                 (%c4-memo-state next-tbl next-order)
                                 (memory-order release))))))
        ans)))))))
