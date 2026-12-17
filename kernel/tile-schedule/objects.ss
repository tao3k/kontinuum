;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Kernel.tile-schedule:
;;;   1. Kernel Moat Phase-0.5 POO TileTaskDescriptor. & Ascent barrier synthesis
;;;   2. Exo 2-style Composable Scheduling Library (stable cursors, inspection,
;;;      fine-grained rewrites) with Legion-style region/privilege/version IR
;;;   3. Independent Gerbil-Ascent Legality Verifier (acyclicity, region WAW/WAR/RAW
;;;      hazards, continuation replay effect-linearity, 0-ULP determinism, budget)
;;;   4. ContinuationSchedule / OnlineContinuationSchedule Joint Solver & Metal
;;;      execution plan lowering.

(import :clan/poo/object
        (only-in :clan/poo/type Type. Record define-type String Bool Symbol Or Exactly element?)
        (only-in :clan/poo/number Integer)
        :gerbil-ascent/program/api
        "./funcs.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(declare (block) (standard-bindings) (extended-bindings))

(export KernelBackendTier
        DeterminismFlag
        PositiveTileCount
        TileOpKind
        WarpRoleKind
        TileTaskContract
        TileTaskDescriptor.
        RMSNormTile.
        QKVProjectionTile.
        TreeAttentionTile.
        SSMStepTile.
        tile-task-valid?
        tile-schedule-cut-policy-valid?
        tile-schedule-dispatch-width-valid?
        tile-schedule-tile-dims-valid?
        tile-schedule-objects-sealed?
        synthesize-megakernel-schedule
        ;; Exo 2 composable schedule & Legion region IR structs
        (struct-out region-access)
        (struct-out sched-cursor)
        (struct-out sched-cut)
        (struct-out sched-op)
        (struct-out sched-program)
        (struct-out legality-report)
        (struct-out joint-cost-profile)
        (struct-out joint-schedule-decision)
        (struct-out metal-exec-plan)
        ;; Canonical workload builders (W1, W2, W3)
        make-canonical-clause-program
        make-mixed-family-decode-program
        make-speculative-tree-program
        ;; Exo 2 inspection & stable cursor API
        find-cursor
        inspect-cursor
        inspect-region-footprint
        inspect-cuts
        ;; Exo 2 composable rewrite primitives
        sched-fuse-region
        sched-place-cut
        sched-set-cut-policy
        sched-pack-shared-prefix
        sched-select-tile
        sched-set-dispatch-width
        compose-schedules
        ;; Independent Ascent legality verifier, joint solver & portable device lowering
        verify-schedule-legality
        solve-joint-schedule
        device-exec-plan?
        lower-schedule-to-device-plan
        lower-schedule-to-metal-plan)

;;; -------------------------------------------------------------------------
;;; 1. Phase-0.5 Persistent Megakernel TileTaskDescriptor. & Barrier Synthesis
;;; -------------------------------------------------------------------------

(define-type KernelBackendTier
  (Or (Exactly 'graph-capture)
      (Exactly 'persistent-megakernel)))

(define-type DeterminismFlag Bool)

(define-type (PositiveTileCount @ Type.)
  .element?: (lambda (v) (and (exact-integer? v) (>= v 1))))

(define-type TileOpKind
  (Or (Exactly 'rmsnorm)
      (Exactly 'qkv-proj)
      (Exactly 'tree-attention)
      (Exactly 'ssm-step)))

(define-type WarpRoleKind
  (Or (Exactly 'tma-producer)
      (Exactly 'mma-consumer)
      (Exactly 'reduction-epilogue)))

(define-type TileTaskContract
  (.cc (Record task-id: [Integer]
               op-kind: [TileOpKind]
               warp-role: [WarpRoleKind]
               depends-on: [Integer]
               batch-invariant?: [Bool])
       identity: 'kontinuum.kernel.tile-task))

(.def TileTaskDescriptor.
  task-id: 1
  op-kind: 'rmsnorm
  warp-role: 'tma-producer
  depends-on: 0
  batch-invariant?: #t)

(.def (RMSNormTile. @ TileTaskDescriptor.)
  task-id: 1
  op-kind: 'rmsnorm
  warp-role: 'tma-producer
  depends-on: 0
  batch-invariant?: #t)

(.def (QKVProjectionTile. @ TileTaskDescriptor.)
  task-id: 2
  op-kind: 'qkv-proj
  warp-role: 'mma-consumer
  depends-on: 1
  batch-invariant?: #t)

(.def (TreeAttentionTile. @ TileTaskDescriptor.)
  task-id: 3
  op-kind: 'tree-attention
  warp-role: 'reduction-epilogue
  depends-on: 2
  batch-invariant?: #t)

(.def (SSMStepTile. @ TileTaskDescriptor.)
  task-id: 4
  op-kind: 'ssm-step
  warp-role: 'mma-consumer
  depends-on: 1
  batch-invariant?: #t)

(def (tile-task-valid? task)
  => :boolean
  (:- (element? TileTaskContract task) :boolean))

(def (tile-schedule-cut-policy-valid? policy) => :boolean
  (or (eq? policy 'keep) (eq? policy 'replay)))

(def (tile-schedule-dispatch-width-valid? width) => :boolean
  (or (eq? width 'serial) (eq? width 'paired)))

(def (tile-schedule-tile-dims-valid? tile-m tile-n) => :boolean
  (and (fixnum? tile-m) (fx> tile-m 0)
       (fixnum? tile-n) (fx> tile-n 0)))

(def (synthesize-megakernel-schedule (tasks :~ (list-of? tile-task-valid?) :- :list))
  (let* ((task-rows (map (lambda (t) (list (.@ t task-id))) tasks))
         (root-rows
          (let loop ((rest tasks) (acc '()))
            (if (null? rest)
              (reverse acc)
              (let ((t (car rest)))
                (loop (cdr rest)
                      (if (= (.@ t depends-on) 0)
                        (cons (list (.@ t task-id)) acc)
                        acc))))))
         (edge-rows
          (let loop ((rest tasks) (acc '()))
            (if (null? rest)
              (reverse acc)
              (let* ((t (car rest))
                     (tid (.@ t task-id))
                     (dep (.@ t depends-on)))
                (loop (cdr rest)
                      (if (> dep 0) (cons (list dep tid) acc) acc))))))
         (prog
          (relational-program
           (relation task_node (tid) task-rows)
           (relation root_node (tid) root-rows)
           (relation dep_edge (src dst) edge-rows)
           (relation barrier (src dst))
           (relation cycle_node (tid))
           (relation wave_candidate (tid wave))
           (relation task_wave (tid max_wave))
           (rule (barrier ?a ?b) (dep_edge ?a ?b))
           (rule (barrier ?a ?c) (barrier ?a ?b) (dep_edge ?b ?c))
           (rule (cycle_node ?a) (barrier ?a ?a))
           (rule (wave_candidate ?r 0) (root_node ?r))
           (rule (wave_candidate ?dst ?w2)
             (wave_candidate ?src ?w1)
             (dep_edge ?src ?dst)
             (where (< ?w1 16))
             (compute ?w2 (+ ?w1 1)))
           (rule (task_wave ?t ?mw)
             (task_node ?t)
             (reduce ?mw (max ?w) (wave_candidate ?t ?w)))
           (limits 32 512 2048)))
         (sess (relational-open-program-session prog))
         (res (relational-program-session-run sess))
         (barriers (relational-program-query res 'barrier))
         (cycles (relational-program-query res 'cycle_node))
         (waves (relational-program-query res 'task_wave))
         (all-det? (andmap (lambda (t) (.@ t batch-invariant?)) tasks)))
    (.o backend-tier: 'persistent-megakernel
        deterministic-reduction?: all-det?
        acyclic?: (null? cycles)
        task-count: (length tasks)
        barrier-edges: barriers
        execution-waves: waves)))

;;; -------------------------------------------------------------------------
;;; 2. Exo 2 Composable Schedule IR + Legion Region Accesses (ADR-0005 final)
;;; -------------------------------------------------------------------------

(defstruct region-access
  ((region-id : :symbol)
   (perm      : :symbol)   ; 'read | 'write | 'reduce
   (version   : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#region-access)

(defstruct sched-cursor
  ((op-id     : :fixnum)
   (op-name   : :symbol)
   (region-id : :symbol))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#sched-cursor)

(defstruct sched-cut
  ((cut-id        : :symbol)
   (after-op-id   : :fixnum)
   (policy        : :symbol) ; 'keep | 'replay
   (saved-regions : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#sched-cut)

(defstruct sched-op
  ((id               : :fixnum)
   (name             : :symbol)
   (op-kind          : :symbol)
   (region-id        : :symbol)
   (tile-m           : :fixnum)
   (tile-n           : :fixnum)
   (effect-kind      : :symbol)  ; 'pure-cow-multishot | 'linear-one-shot | 'committed-external
   (batch-invariant? : :boolean)
   (accesses         : :list)    ; list of region-access
   (after-ids        : :list)    ; list of fixnum
   (cost-us          : :fixnum)
   (replay-scope-cut : :symbol)) ; 'none or cut-id
  transparent: #t
  final: #t
  id: tao3k/kontinuum#sched-op)

(defstruct sched-program
  ((name             : :symbol)
   (ops              : :list)    ; list of sched-op
   (cuts             : :list)    ; list of sched-cut
   (pack-group-width : :fixnum)
   (dispatch-width   : :symbol)  ; 'serial | 'paired
   (require-0ulp?    : :boolean)
   (budget-pages     : :fixnum)
   (peak-pages       : :fixnum)
   (history          : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#sched-program)

(defstruct legality-report
  ((legal?             : :boolean)
   (acyclic?           : :boolean)
   (hazard-pairs       : :list)
   (illegal-replay-ops : :list)
   (non-det-ops        : :list)
   (budget-ok?         : :boolean)
   (wave-count         : :fixnum)
   (verify-us          : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#legality-report)

(defstruct joint-cost-profile
  ((forward-us        : :integer)
   (setup-us          : :integer)
   (restore-us        : :integer)
   (replay-extra-us   : :integer)
   (suffix-us         : :integer)
   (pair-tax-keep-us  : :integer)
   (pair-tax-replay-us : :integer)
   (base-pages        : :integer)
   (saved-pages       : :integer)
   (lane-pages-keep   : :integer)
   (lane-pages-replay : :integer)
   (cold-peak-pages   : :integer)
   (budget-pages      : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#joint-cost-profile)

(defstruct joint-schedule-decision
  ((feasible?          : :boolean)
   (layout             : :symbol)
   (width-choices      : :list)
   (total-us           : :integer)
   (peak-pages         : :integer)
   (wait-for-orphan?   : :boolean)
   (sep-forward-us     : :integer)
   (sep-keep-serial-us : :integer)
   (sep-greedy-us      : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#joint-schedule-decision)

(defstruct metal-exec-plan
  ((program-name         : :symbol)
   (legality-ok?         : :boolean)
   (det-gemm             : :fixnum)
   (prefill-chunk        : :fixnum)
   (max-batch            : :fixnum)
   (pack-group-width     : :fixnum)
   (cut-policy           : :symbol)
   (dispatch-width       : :symbol)
   (wait-for-orphan?     : :boolean)
   (fused-region-count   : :fixnum)
   (static-eliminated-ops : :fixnum)
   (runtime-cut-count    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#metal-exec-plan)

;;; -------------------------------------------------------------------------
;;; 3. Three Canonical Workloads (W1 Rollback, W2 Mixed-Family Decode, W3 Tree)
;;; -------------------------------------------------------------------------

(def (make-canonical-clause-program (budget-pages : :fixnum := 6)) => sched-program
  (make-sched-program
    'w1-clause-rollback
    (list
      (make-sched-op 1 'prefix-prefill 'qkv-proj 'r-prefill 64 64 'pure-cow-multishot #t
                     (list (make-region-access 'kv-prefix 'write 0)) '() 1200 'none)
      (make-sched-op 2 'clause1-decode 'tree-attention 'r-clause1 16 64 'pure-cow-multishot #t
                     (list (make-region-access 'kv-prefix 'read 0) (make-region-access 'kv-clause1 'write 1)) '(1) 600 'none)
      (make-sched-op 3 'clause1-verify 'rmsnorm 'r-verify 8 32 'pure-cow-multishot #t
                     (list (make-region-access 'kv-clause1 'read 1) (make-region-access 'poo-facts 'read 1)) '(2) 40 'none)
      (make-sched-op 4 'clause2-decode 'tree-attention 'r-clause2 16 64 'pure-cow-multishot #t
                     (list (make-region-access 'kv-prefix 'read 0) (make-region-access 'kv-clause1 'read 1)
                           (make-region-access 'kv-clause2 'write 2)) '(3) 550 'none)
      (make-sched-op 5 'sse-commit 'ssm-step 'r-commit 8 32 'committed-external #t
                     (list (make-region-access 'kv-clause2 'read 2) (make-region-access 'sse-log 'write 2)) '(4) 20 'none))
    '() 1 'serial #t budget-pages 5 '()))

(def (make-mixed-family-decode-program (budget-pages : :fixnum := 16)) => sched-program
  (make-sched-program
    'w2-mixed-family-cow-decode
    (list
      (make-sched-op 1 'famA-norm 'rmsnorm 'r-famA-0 8 64 'pure-cow-multishot #t
                     (list (make-region-access 'kv-famA 'read 0) (make-region-access 'act-famA 'write 1)) '() 90 'none)
      (make-sched-op 2 'famA-gqa 'tree-attention 'r-famA-1 8 64 'pure-cow-multishot #t
                     (list (make-region-access 'kv-famA 'read 0) (make-region-access 'act-famA 'read 1)
                           (make-region-access 'out-famA 'write 1)) '(1) 240 'none)
      (make-sched-op 3 'famB-norm 'rmsnorm 'r-famB-0 8 64 'pure-cow-multishot #t
                     (list (make-region-access 'kv-famB 'read 0) (make-region-access 'act-famB 'write 1)) '() 90 'none)
      (make-sched-op 4 'famB-gqa 'tree-attention 'r-famB-1 8 64 'pure-cow-multishot #t
                     (list (make-region-access 'kv-famB 'read 0) (make-region-access 'act-famB 'read 1)
                           (make-region-access 'out-famB 'write 1)) '(3) 240 'none))
    '() 1 'serial #t budget-pages 6 '()))

(def (make-speculative-tree-program (budget-pages : :fixnum := 12)) => sched-program
  (make-sched-program
    'w3-speculative-tree-tool
    (list
      (make-sched-op 1 'root-prefill 'qkv-proj 'r-root 64 64 'pure-cow-multishot #t
                     (list (make-region-access 'kv-root 'write 0)) '() 1000 'none)
      (make-sched-op 2 'tool-quote-rpc 'ssm-step 'r-tool 8 32 'linear-one-shot #t
                     (list (make-region-access 'tool-ledger 'write 1)) '(1) 150 'none)
      (make-sched-op 3 'branch-a-draft 'tree-attention 'r-bra 16 64 'pure-cow-multishot #t
                     (list (make-region-access 'kv-root 'read 0) (make-region-access 'tool-ledger 'read 1)
                           (make-region-access 'kv-branch-a 'write 2)) '(2) 320 'none)
      (make-sched-op 4 'branch-b-draft 'tree-attention 'r-brb 16 64 'pure-cow-multishot #t
                     (list (make-region-access 'kv-root 'read 0) (make-region-access 'tool-ledger 'read 1)
                           (make-region-access 'kv-branch-b 'write 2)) '(2) 320 'none))
    '() 1 'serial #t budget-pages 6 '()))

;;; -------------------------------------------------------------------------
;;; 4. Exo 2 Stable Cursor Addressing, Inspection & Composable Rewrites
;;; -------------------------------------------------------------------------

(def (find-cursor (prog : sched-program) (op-name : :symbol))
  (using (p prog :- sched-program)
    (let loop ((xs p.ops))
      (cond
       ((null? xs) #f)
       ((eq? (sched-op-name (car xs)) op-name)
        (let ((op (car xs)))
          (make-sched-cursor (sched-op-id op) (sched-op-name op) (sched-op-region-id op))))
       (else (loop (cdr xs)))))))

(def (inspect-cursor (prog : sched-program) (cursor : sched-cursor))
  (using (p prog :- sched-program)
    (using (c cursor :- sched-cursor)
      (let loop ((xs p.ops))
        (cond
         ((null? xs) #f)
         ((or (fx= (sched-op-id (car xs)) c.op-id)
              (eq? (sched-op-name (car xs)) c.op-name))
          (car xs))
         (else (loop (cdr xs))))))))

(def (inspect-region-footprint (prog : sched-program))
  => :list
  (using (p prog :- sched-program)
    (let lp-ops ((ops p.ops) (acc '()))
      (if (null? ops)
        (reverse acc)
        (let ((op (:- (car ops) sched-op)))
          (let lp-acc ((accs (sched-op-accesses op)) (a2 acc))
            (if (null? accs)
              (lp-ops (cdr ops) a2)
              (let ((a (:- (car accs) region-access)))
                (lp-acc (cdr accs)
                        (cons (list (region-access-region-id a)
                                    (region-access-perm a)
                                    (region-access-version a)
                                    (sched-op-id op))
                              a2))))))))))

(def (inspect-cuts (prog : sched-program))
  => :list
  (using (p prog :- sched-program) p.cuts))

(def (sched-fuse-region (prog : sched-program)
                        (cur-a : sched-cursor)
                        (cur-b : sched-cursor)
                        (fused-region-id : :symbol))
  => sched-program
  (using (p prog :- sched-program)
    (let ((id-a (sched-cursor-op-id cur-a))
          (id-b (sched-cursor-op-id cur-b)))
      (make-sched-program
        p.name
        (map (lambda ((op :- sched-op))
               (if (or (fx= op.id id-a) (fx= op.id id-b))
                 (make-sched-op op.id op.name op.op-kind fused-region-id
                                op.tile-m op.tile-n op.effect-kind op.batch-invariant?
                                op.accesses op.after-ids op.cost-us op.replay-scope-cut)
                 op))
             p.ops)
        p.cuts p.pack-group-width p.dispatch-width p.require-0ulp?
        p.budget-pages p.peak-pages
        (cons (list 'fuse-region id-a id-b fused-region-id) p.history)))))

;;; Place a continuation cut after `after-cursor`. Ops with id <= after-op-id
;;; fall inside the cut's replay scope if `policy` is 'replay (and are verified
;;; by Ascent for replayable effect linearity).
(def (sched-place-cut (prog : sched-program)
                      (after-cursor : sched-cursor)
                      (cut-id : :symbol)
                      (policy : :symbol))
  => sched-program
  (unless (tile-schedule-cut-policy-valid? policy)
    (error "sched-place-cut: invalid cut policy" policy))
  (using (p prog :- sched-program)
    (let* ((cut-op-id (sched-cursor-op-id after-cursor))
           (saved-regs (if (eq? policy 'keep)
                         (let lp ((ops p.ops) (acc '()))
                           (if (null? ops)
                             (reverse acc)
                             (let ((op (:- (car ops) sched-op)))
                               (if (fx<= (sched-op-id op) cut-op-id)
                                 (let lp2 ((accs (sched-op-accesses op)) (a2 acc))
                                   (if (null? accs)
                                     (lp (cdr ops) a2)
                                     (lp2 (cdr accs) (cons (region-access-region-id (car accs)) a2))))
                                 (lp (cdr ops) acc)))))
                         '()))
           (new-cut (make-sched-cut cut-id cut-op-id policy saved-regs))
           (new-ops (map (lambda ((op :- sched-op))
                           (if (fx<= op.id cut-op-id)
                             (make-sched-op op.id op.name op.op-kind op.region-id
                                            op.tile-m op.tile-n op.effect-kind op.batch-invariant?
                                            op.accesses op.after-ids op.cost-us cut-id)
                             op))
                         p.ops))
           (new-peak (if (eq? policy 'keep) (fx+ p.peak-pages 1) p.peak-pages)))
      (make-sched-program
        p.name new-ops (cons new-cut p.cuts)
        p.pack-group-width p.dispatch-width p.require-0ulp?
        p.budget-pages new-peak
        (cons (list 'place-cut cut-id cut-op-id policy) p.history)))))

(def (sched-set-cut-policy (prog : sched-program) (cut-id : :symbol) (policy : :symbol))
  => sched-program
  (unless (tile-schedule-cut-policy-valid? policy)
    (error "sched-set-cut-policy: invalid cut policy" policy))
  (using (p prog :- sched-program)
    (let ((new-cuts (map (lambda ((c :- sched-cut))
                           (if (eq? c.cut-id cut-id)
                             (make-sched-cut c.cut-id c.after-op-id policy c.saved-regions)
                             c))
                         p.cuts)))
      (make-sched-program
        p.name p.ops new-cuts
        p.pack-group-width p.dispatch-width p.require-0ulp?
        p.budget-pages p.peak-pages
        (cons (list 'set-cut-policy cut-id policy) p.history)))))

(def (sched-pack-shared-prefix (prog : sched-program) (group-width : :fixnum))
  => sched-program
  (unless (fx>= group-width 1)
    (error "sched-pack-shared-prefix: group-width must be >= 1" group-width))
  (using (p prog :- sched-program)
    (make-sched-program
      p.name p.ops p.cuts group-width p.dispatch-width p.require-0ulp?
      p.budget-pages p.peak-pages
      (cons (list 'pack-shared-prefix group-width) p.history))))

(def (sched-select-tile (prog : sched-program)
                        (cursor : sched-cursor)
                        (tile-m : :fixnum)
                        (tile-n : :fixnum))
  => sched-program
  (unless (tile-schedule-tile-dims-valid? tile-m tile-n)
    (error "sched-select-tile: tile dimensions must be positive" tile-m tile-n))
  (using (p prog :- sched-program)
    (let ((target-id (sched-cursor-op-id cursor)))
      (make-sched-program
        p.name
        (map (lambda ((op :- sched-op))
               (if (fx= op.id target-id)
                 (make-sched-op op.id op.name op.op-kind op.region-id
                                tile-m tile-n op.effect-kind op.batch-invariant?
                                op.accesses op.after-ids op.cost-us op.replay-scope-cut)
                 op))
             p.ops)
        p.cuts p.pack-group-width p.dispatch-width p.require-0ulp?
        p.budget-pages p.peak-pages
        (cons (list 'select-tile target-id tile-m tile-n) p.history)))))

(def (sched-set-dispatch-width (prog : sched-program) (width : :symbol))
  => sched-program
  (unless (tile-schedule-dispatch-width-valid? width)
    (error "sched-set-dispatch-width: invalid dispatch width" width))
  (using (p prog :- sched-program)
    (make-sched-program
      p.name p.ops p.cuts p.pack-group-width width p.require-0ulp?
      p.budget-pages p.peak-pages
      (cons (list 'set-dispatch-width width) p.history))))

(def (compose-schedules . rules)
  (lambda ((prog : sched-program))
    (foldl (lambda (rule cur) (rule cur)) prog rules)))

;;; -------------------------------------------------------------------------
;;; 5. Independent Gerbil-Ascent Legality Verifier
;;; -------------------------------------------------------------------------

(def (%build-cut-policy-table (cuts : :list))
  (let ((tbl (make-table test: eq?)))
    (for-each (lambda ((c :- sched-cut))
                (unless (table-ref tbl c.cut-id #f)
                  (table-set! tbl c.cut-id (cut-policy->code c.policy))))
              cuts)
    tbl))

(def (verify-schedule-legality (prog : sched-program))
  => legality-report
  (let ((t0 (host-clock-now-s)))
    (using (p prog :- sched-program)
      (let* ((reg-tbl (make-table test: eq?))
             (cut-tbl (and (pair? p.cuts) (%build-cut-policy-table p.cuts)))
             (op-rows
              (map (lambda ((op :- sched-op))
                     (list op.id
                           (effect-class->code op.effect-kind)
                           (if op.batch-invariant? 1 0)
                           (if (or (not cut-tbl) (eq? op.replay-scope-cut 'none))
                             0
                             (:- (table-ref cut-tbl op.replay-scope-cut 0) :fixnum))))
                   p.ops))
             (root-rows
              (let loop ((xs p.ops) (acc '()))
                (if (null? xs)
                  (reverse acc)
                  (let ((op (car xs)))
                    (loop (cdr xs)
                          (if (null? (sched-op-after-ids op))
                            (cons (list (sched-op-id op)) acc)
                            acc))))))
             (edge-rows
              (let lp-ops ((xs p.ops) (acc '()))
                (if (null? xs)
                  (reverse acc)
                  (let ((op (:- (car xs) sched-op)))
                    (let lp-d ((ds (sched-op-after-ids op)) (a2 acc))
                      (if (null? ds)
                        (lp-ops (cdr xs) a2)
                        (lp-d (cdr ds) (cons (list (car ds) (sched-op-id op)) a2))))))))
             (acc-rows
              (let lp-ops ((xs p.ops) (acc '()))
                (if (null? xs)
                  (reverse acc)
                  (let ((op (:- (car xs) sched-op)))
                    (let lp-a ((as (sched-op-accesses op)) (a2 acc))
                      (if (null? as)
                        (lp-ops (cdr xs) a2)
                        (let ((a (:- (car as) region-access)))
                          (lp-a (cdr as)
                                (cons (list (sched-op-id op)
                                            (symbol->stable-id reg-tbl (region-access-region-id a))
                                            (perm->code (region-access-perm a))
                                            (region-access-version a))
                                      a2)))))))))
             (req-det-rows (if p.require-0ulp? '((1)) '()))
             (ascent-prog
              (relational-program
               (relation op_info (oid eff det replay_pol) op-rows)
               (relation root_op (oid) root-rows)
               (relation dep_edge (src dst) edge-rows)
               (relation reg_acc (oid reg_id perm ver) acc-rows)
               (relation require_0ulp (flag) req-det-rows)
               ;; Derived relations
               (relation trans_dep (a b))
               (relation cycle_node (n))
               (relation ordered_pair (a b))
               (relation region_hazard (a b reg_id))
               (relation illegal_replay_op (oid))
               (relation non_det_op (oid))
               (relation wave_cand (oid w))
               (relation op_wave (oid mw))
               ;; Transitive dependency & acyclicity
               (rule (trans_dep ?a ?b) (dep_edge ?a ?b))
               (rule (trans_dep ?a ?c) (trans_dep ?a ?b) (dep_edge ?b ?c))
               (rule (cycle_node ?n) (trans_dep ?n ?n))
               (rule (ordered_pair ?a ?b) (trans_dep ?a ?b))
               (rule (ordered_pair ?a ?b) (trans_dep ?b ?a))
               ;; Legion region hazard: unordered distinct ops touching the same
               ;; (region, version) where at least one writes/reduces (perm > 0).
               (rule (region_hazard ?a ?b ?reg)
                 (reg_acc ?a ?reg ?pa ?ver)
                 (reg_acc ?b ?reg ?pb ?ver)
                 (where (< ?a ?b))
                 (where (< 0 ?pa))
                 (not (ordered_pair ?a ?b)))
               (rule (region_hazard ?a ?b ?reg)
                 (reg_acc ?a ?reg ?pa ?ver)
                 (reg_acc ?b ?reg ?pb ?ver)
                 (where (< ?a ?b))
                 (where (< 0 ?pb))
                 (not (ordered_pair ?a ?b)))
               ;; Continuation effect linearity: replaying a linear-one-shot (1) or
               ;; committed-external (2) op inside a 'replay cut (replay_pol = 1) is illegal.
               (rule (illegal_replay_op ?oid)
                 (op_info ?oid ?eff ?det 1)
                 (where (< 0 ?eff)))
               ;; 0-ULP determinism gate
               (rule (non_det_op ?oid)
                 (require_0ulp 1)
                 (op_info ?oid ?eff 0 ?rpol))
               ;; Execution wave depth
               (rule (wave_cand ?r 0) (root_op ?r))
               (rule (wave_cand ?dst ?w2)
                 (wave_cand ?src ?w1)
                 (dep_edge ?src ?dst)
                 (where (< ?w1 32))
                 (compute ?w2 (+ ?w1 1)))
               (rule (op_wave ?oid ?mw)
                 (op_info ?oid ?eff ?det ?rpol)
                 (reduce ?mw (max ?w) (wave_cand ?oid ?w)))
               (limits 256 2048 8192)))
             (res (relational-program-session-run (relational-open-program-session ascent-prog)))
             (cycles (relational-program-query res 'cycle_node))
             (hazards (relational-program-query res 'region_hazard))
             (bad-replays (map car (relational-program-query res 'illegal_replay_op)))
             (non-dets (map car (relational-program-query res 'non_det_op)))
             (waves (relational-program-query res 'op_wave))
             (max-w (if (null? waves) 0 (foldl (lambda (w m) (fxmax m (:- (cadr w) :fixnum))) 0 waves)))
             (budget-ok? (and (fx> p.budget-pages 0)
                              (fx>= p.peak-pages 0)
                              (fx<= p.peak-pages p.budget-pages)))
             (acyclic? (null? cycles))
             (legal? (and acyclic?
                          (null? hazards)
                          (null? bad-replays)
                          (null? non-dets)
                          budget-ok?))
             (us (max 1 (inexact->exact (round (* (- (host-clock-now-s) t0) 1000000.0))))))
        (make-legality-report
          legal? acyclic? hazards bad-replays non-dets budget-ok?
          (if (null? waves) 0 (fx+ max-w 1))
          us)))))

;;; -------------------------------------------------------------------------
;;; 6. Joint Continuation-Aware Solver & Lowering to Concrete Metal Plan
;;; -------------------------------------------------------------------------

(def (solve-joint-schedule (prof : joint-cost-profile) (windows : :list))
  => joint-schedule-decision
  (using (p prof :- joint-cost-profile)
    (let ((eval-layout
            (lambda (pol width)
              (evaluate-layout-trace
                p.forward-us p.setup-us p.restore-us p.replay-extra-us p.suffix-us
                p.pair-tax-keep-us p.pair-tax-replay-us
                p.base-pages p.saved-pages p.lane-pages-keep p.lane-pages-replay
                p.cold-peak-pages p.budget-pages pol width windows))))
      (let-values (((r-ser-ok? r-ser-us r-ser-pk _rw0 _rws0) (eval-layout 'replay 'serial))
                   ((k-ser-ok? k-ser-us k-ser-pk _kw0 _kws0) (eval-layout 'keep 'serial))
                   ((r-best-ok? r-best-us r-best-pk r-best-wait? r-best-widths) (eval-layout 'replay 'adaptive-best))
                   ((k-best-ok? k-best-us k-best-pk k-best-wait? k-best-widths) (eval-layout 'keep 'adaptive-best)))
        (let* ((sep-fwd (if r-ser-ok? r-ser-us -1))
               (sep-keep (if k-ser-ok? k-ser-us -1))
               (sep-greedy (if r-best-ok? r-best-us -1)))
          (cond
           ((and r-best-ok? k-best-ok?)
            (if (< k-best-us r-best-us)
              (make-joint-schedule-decision #t 'keep k-best-widths k-best-us k-best-pk k-best-wait? sep-fwd sep-keep sep-greedy)
              (make-joint-schedule-decision #t 'replay r-best-widths r-best-us r-best-pk r-best-wait? sep-fwd sep-keep sep-greedy)))
           (k-best-ok?
            (make-joint-schedule-decision #t 'keep k-best-widths k-best-us k-best-pk k-best-wait? sep-fwd sep-keep sep-greedy))
           (r-best-ok?
            (make-joint-schedule-decision #t 'replay r-best-widths r-best-us r-best-pk r-best-wait? sep-fwd sep-keep sep-greedy))
           (else
            (make-joint-schedule-decision #f 'infeasible '() -1 (max r-ser-pk k-ser-pk) #f sep-fwd sep-keep sep-greedy))))))))

(def (distinct-region-count (ops : :list))
  => :fixnum
  (let ((tbl (make-table test: eq?)))
    (for-each (lambda ((op :- sched-op)) (table-set! tbl op.region-id #t)) ops)
    (:- (table-length tbl) :fixnum)))

(def (tile-schedule-objects-sealed?) => :boolean
  (and (tile-task-valid? RMSNormTile.)
       (tile-task-valid? QKVProjectionTile.)
       (tile-task-valid? TreeAttentionTile.)
       (tile-task-valid? SSMStepTile.)
       (tile-schedule-cut-policy-valid? 'keep)
       (tile-schedule-cut-policy-valid? 'replay)
       (not (tile-schedule-cut-policy-valid? 'bogus))
       (tile-schedule-dispatch-width-valid? 'serial)
       (tile-schedule-dispatch-width-valid? 'paired)
       (not (tile-schedule-dispatch-width-valid? 'invalid))
       (tile-schedule-tile-dims-valid? 32 64)
       (not (tile-schedule-tile-dims-valid? 0 64))))

(force-object TileTaskDescriptor.)
(force-object RMSNormTile.)
(force-object QKVProjectionTile.)
(force-object TreeAttentionTile.)
(force-object SSMStepTile.)

(def (device-exec-plan? x) => :boolean
  (metal-exec-plan? x))

(def (lower-schedule-to-device-plan (prog : sched-program)
                                    (decision : joint-schedule-decision))
  => metal-exec-plan
  (lower-schedule-to-metal-plan prog decision))

(def (lower-schedule-to-metal-plan (prog : sched-program)
                                   (decision : joint-schedule-decision))
  => metal-exec-plan
  (using (p prog :- sched-program)
    (using (d decision :- joint-schedule-decision)
      (let* ((report (verify-schedule-legality p))
             (ok? (and (legality-report-legal? report) d.feasible?))
             (region-cnt (distinct-region-count p.ops))
             (op-cnt (length p.ops))
             (eliminated (max 0 (fx- op-cnt region-cnt)))
             (cut-cnt (length p.cuts))
             (width (if (and (pair? d.width-choices)
                             (or (eq? (car d.width-choices) 'paired)
                                 (eq? (car d.width-choices) 'wait-paired)))
                      'paired
                      p.dispatch-width))
             (max-b (if (eq? width 'paired) (max 2 p.pack-group-width) 1)))
        (make-metal-exec-plan
          p.name ok?
          (if p.require-0ulp? 1 0)
          128
          max-b
          p.pack-group-width
          d.layout
          width
          d.wait-for-orphan?
          region-cnt
          eliminated
          cut-cnt)))))
