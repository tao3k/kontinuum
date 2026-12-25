;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Hardware Deterministic 5-Pipe NPU Cycle/Microsecond Gantt Simulator &
;;; Static CST Event-Graph Extractor (`kernel/s-tile-lang/pipe-gantt.ss`).
;;;
;;; Models the five decoupled asynchronous hardware pipelines of modern NPUs
;;; (`Ascend 910B/910C`, `TPU v5e`, `XDNA2`, or any `.cc` L1 dynamic physics profile):
;;;   `(MTE2, MTE1, Cube, Vector, MTE3)`
;;; under Ping-Pong Double Buffering (`double-buffer in {1, 2}`), directed
;;; `SetFlag`/`WaitFlag` event dependencies, `1 AIC : 2 AIV` cross-core
;;; synchronization, and multi-pool on-chip SRAM high-water marks
;;; `(ub, l1, l0a, l0b, l0c)`.
;;;
;;; `extract-c-tree-npu-event-dag` & `simulate-c-tree-npu-5pipe-gantt` directly
;;; extract real emitted `DataCopyPad` / `LoadData2D` / `Mmad` / `Fixpipe` /
;;; vector ops / `SetFlag` / `WaitFlag` / `CrossCoreSetFlag` / `pipe_barrier`
;;; instructions from compiled `c-node` CSTs and compute exact DAG critical-path
;;; makespans and exposed WaitFlag bubbles.
;;;
;;; Strictly ZERO C/FFI, ZERO `eval`, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .o .@ .cc .has? object? force-object)
        (only-in :clan/poo/type define-type Type. Record Symbol Bool List)
        (only-in :clan/poo/number Real)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c/npu-audit
        "contract.ss"
        "receipt-base.ss"
        "./target-physics.ss"
        "pipe-dag.ss")

(export
  (import: "./target-physics.ss")
  (import: "pipe-dag.ss")
  NpuGanttEventContract
  NpuPipeGanttReceiptContract
  simulate-npu-5pipe-gantt
  simulate-c-tree-npu-5pipe-gantt
  analyze-cst-npu-bottleneck
  certify-npu-cst
  certify-npu-kernel-ast
  npu-bottleneck-report->hash
  npu-pipe-gantt-receipt->hash)

(declare (block) (standard-bindings) (extended-bindings))

;; ---------------------------------------------------------------------------
;; 1. Gantt Event & Receipt POO Contracts
;; ---------------------------------------------------------------------------

(define-type NpuGanttEventContract
  (.cc (Record iter:           [NonNegativeInt]
               slot:           [NonNegativeInt]
               pipe:           [Symbol]
               start-us:       [NonNegativeReal]
               end-us:         [NonNegativeReal]
               wait-bubble-us: [NonNegativeReal])
       identity: 'kontinuum.kernel.tile-crucible.npu-gantt-event))

(define-type (PlainListType @ Type.)
  .element?: list?)

(define-type NpuPipeGanttReceiptContract
  (.cc (Record admitted?:                 [Bool]
               reason:                    [Symbol]
               profile-id:                [Symbol]
               iterations:                [PositiveInt]
               double-buffer:             [PositiveInt]
               sync-mode:                 [Symbol]
               total-us:                  [NonNegativeReal]
               exposed-wait-bubble-us:    [NonNegativeReal]
               overlap-efficiency-pct:    [NonNegativeReal]
               aic-aiv-load-balance-ratio:[NonNegativeReal]
               pipe-utilizations:         [PlainListType]
               sram-high-water-bytes:     [PlainListType]
               sram-overflow-pools:       [PlainListType]
               timeline-events:           [(List NpuGanttEventContract)])
       identity: 'kontinuum.kernel.tile-crucible.npu-pipe-gantt-receipt))

;; ---------------------------------------------------------------------------
;; 2. Safe Closed-Alphabet Accessors, SKU Resolver & Timing Helpers
;; ---------------------------------------------------------------------------

(def (%obj? v) => :boolean (npu-config-obj? v))
(def (%get tbl (kstr : :string) (ksym : :symbol) default) (npu-config-get tbl kstr ksym default))
(def (%to-sym v default) (npu-config-sym v default))
(def (%round-3 (v : :flonum)) => :flonum (npu-round-3 v))

(def (%dtype-weight-bytes (dt : :symbol)) => :flonum
  (with-catch
    (lambda (_e) 2.0)
    (lambda () (exact->inexact (quant-dtype-bytes-per-weight dt)))))

(def (%rejected-gantt (why : :symbol) (prof-id : :symbol) (iters : :fixnum) (db : :fixnum) (sync-m : :symbol)
                      (hw-alist : :list) (ov-pools : :list))
  (.o admitted?: #f
      reason: why
      profile-id: prof-id
      iterations: (fxmax 1 iters)
      double-buffer: (if (fx= db 2) 2 1)
      sync-mode: sync-m
      total-us: 0.0
      exposed-wait-bubble-us: 0.0
      overlap-efficiency-pct: 0.0
      aic-aiv-load-balance-ratio: 0.0
      pipe-utilizations: '((MTE2 . 0.0) (MTE1 . 0.0) (Cube . 0.0) (Vector . 0.0) (MTE3 . 0.0))
      sram-high-water-bytes: hw-alist
      sram-overflow-pools: ov-pools
      timeline-events: '()))

;; ---------------------------------------------------------------------------
;; 3. Parametric 5-Pipe Deterministic Event-Graph Simulator
;; ---------------------------------------------------------------------------

(def (simulate-npu-5pipe-gantt spec (physics-arg #f))
  (if (not (%obj? spec))
    (%rejected-gantt 'invalid-npu-gantt-spec 'ascend-910b 1 1 'directed-pingpong '() '())
    (let* ((prof-raw  (%get spec "npu_profile" 'npu-profile #f))
           (phys-ov   (%get spec "physics_override" 'physics-override #f))
           (physics   (with-catch
                        (lambda (_e) #f)
                        (lambda ()
                          (cond
                            ((object? physics-arg)
                             (if phys-ov (resolve-npu-physics physics-arg phys-ov) physics-arg))
                            (prof-raw (resolve-npu-physics prof-raw phys-ov))
                            (phys-ov  (resolve-npu-physics Ascend910BPhysics. phys-ov))
                            (else     Ascend910BPhysics.))))))
      (if (not (object? physics))
        (%rejected-gantt 'unknown-npu-physics-profile 'unknown 1 1 'directed-pingpong '() '())
        (let* ((prof-id   (if (.has? physics profile-id) (.@ physics profile-id) 'ascend-910b))
               (iters     (%get spec "iterations"             'iterations 4))
               (db        (%get spec "double_buffer"          'double-buffer 2))
               (tm        (%get spec "tile_m"                 'tile-m 64))
               (tn        (%get spec "tile_n"                 'tile-n 64))
               (tk        (%get spec "tile_k"                 'tile-k 64))
               (qdt       (%to-sym (%get spec "quant_dtype"   'quant-dtype 'fp16) 'fp16))
               (disagg?   (%get spec "aic_aiv_disaggregated"  'aic-aiv-disaggregated #t))
               (pipe-all? (%get spec "use_pipe_all"           'use-pipe-all #f))
               (vec-ops   (%get spec "vector_ops_per_elem"    'vector-ops-per-elem 6))
               (smode     (cond (pipe-all? 'pipe-all-barrier)
                                (disagg?   'aic-aiv-workspace-pingpong)
                                (else      'directed-pingpong))))
          (if (not (and (fixnum? iters) (fx>= iters 1) (fx<= iters 64)
                        (fixnum? db) (or (fx= db 1) (fx= db 2))
                        (fixnum? tm) (fx>= tm 16) (fx= (fxmodulo tm 16) 0)
                        (fixnum? tn) (fx>= tn 16) (fx= (fxmodulo tn 16) 0)
                        (fixnum? tk) (fx>= tk 16) (fx= (fxmodulo tk 16) 0)
                        (fixnum? vec-ops) (fx>= vec-ops 1)
                        (boolean? disagg?) (boolean? pipe-all?)))
            (%rejected-gantt 'malformed-npu-gantt-parameters prof-id 1 1 smode '() '())
            (let* ((budgets   (.@ physics sram-pools-bytes))
                   (w-bpw     (%dtype-weight-bytes qdt))
                   (a-bytes   (fx* tm (fx* tk 2)))
                   (b-f16     (fx* tn (fx* tk 2)))
                   (b-raw     (inexact->exact (ceiling (* (exact->inexact (fx* tn tk)) w-bpw))))
                   (c-bytes   (fx* tm (fx* tn 4)))
                   (ub-raw    (fx+ (if (memq qdt '(q2_lm64 q4_0 q4_k iq4_xs)) (fx+ b-raw b-f16) 0)
                                   (fx* 2 c-bytes)))
                   (l1-raw    (fx+ a-bytes b-f16))
                   (l0a-raw   a-bytes)
                   (l0b-raw   b-f16)
                   (l0c-raw   c-bytes)
                   (hw-alist  (list (cons 'ub  (fx* ub-raw  db))
                                    (cons 'l1  (fx* l1-raw  db))
                                    (cons 'l0a (fx* l0a-raw db))
                                    (cons 'l0b (fx* l0b-raw db))
                                    (cons 'l0c (fx* l0c-raw db))))
                   (ov-pools  (let lp ((xs hw-alist) (acc '()))
                                (if (null? xs)
                                  (reverse acc)
                                  (let* ((p (caar xs)) (used (cdar xs))
                                         (cap-p (assq p budgets)))
                                    (if (and cap-p (fx> used (cdr cap-p)))
                                      (lp (cdr xs) (cons (list p used (cdr cap-p)) acc))
                                      (lp (cdr xs) acc)))))))
              (if (pair? ov-pools)
                (%rejected-gantt 'npu-sram-pool-overflow prof-id iters db smode hw-alist ov-pools)
                (let* ((hbm-bw   (flmax 10.0  (exact->inexact (.@ physics hbm-bw-gbps))))
                       (l1-bw    (flmax 50.0  (exact->inexact (.@ physics l1-bw-gbps))))
                       (ub-bw    (flmax 50.0  (exact->inexact (.@ physics ub-bw-gbps))))
                       (cube-tf  (flmax 1.0   (exact->inexact (.@ physics cube-tflops))))
                       (vec-tf   (flmax 0.5   (exact->inexact (.@ physics vec-tflops))))
                       (aiv-cnt  (exact->inexact (fxmax 1 (.@ physics aic-to-aiv-ratio))))
                       (flag-us  (exact->inexact (.@ physics flag-sync-us)))
                       (xc-us    (exact->inexact (.@ physics cross-core-sync-us)))
                       (pall-us  (exact->inexact (.@ physics pipe-all-drain-us)))
                       (edge-us  (if pipe-all? pall-us flag-us))
                       (cv-us    (if pipe-all? pall-us (if disagg? xc-us flag-us)))
                       (d-mte2   (flmax 0.005 (fl/ (exact->inexact (fx+ a-bytes b-raw)) (fl* hbm-bw 1000.0))))
                       (d-mte1   (flmax 0.005 (fl/ (exact->inexact (fx+ a-bytes b-f16)) (fl* l1-bw  1000.0))))
                       (d-cube   (flmax 0.005 (fl/ (fl* 2.0 (fl* (exact->inexact tm)
                                                                 (fl* (exact->inexact tn) (exact->inexact tk))))
                                                   (fl* cube-tf 1.0e6))))
                       (unpack-ops (if (memq qdt '(q2_lm64 q4_0 q4_k iq4_xs)) (fx* 4 (fx* tn tk)) 0))
                       (v-flops  (exact->inexact (fx+ unpack-ops (fx* vec-ops (fx* tm tn)))))
                       (v-eff-tf (if disagg? (fl* vec-tf aiv-cnt) vec-tf))
                       (d-vec    (flmax 0.005 (flmax (fl/ v-flops (fl* v-eff-tf 1.0e6))
                                                     (fl/ (exact->inexact c-bytes) (fl* ub-bw 1000.0)))))
                       (d-mte3   (flmax 0.005 (fl/ (exact->inexact c-bytes) (fl* hbm-bw 1000.0))))
                       (end-mte2 (make-vector iters 0.0))
                       (end-mte1 (make-vector iters 0.0))
                       (end-cube (make-vector iters 0.0))
                       (end-vec  (make-vector iters 0.0))
                       (end-mte3 (make-vector iters 0.0))
                       (events   '())
                       (bubble-sum 0.0)
                       (busy-mte2 0.0) (busy-mte1 0.0) (busy-cube 0.0) (busy-vec 0.0) (busy-mte3 0.0))
                  (def (record! it sl pp prev-free dep-ready dur vec-ends)
                    (let* ((st  (flmax prev-free dep-ready))
                           (en  (fl+ st dur))
                           (bub (flmax 0.0 (fl- st prev-free))))
                      (vector-set! vec-ends it en)
                      (set! bubble-sum (fl+ bubble-sum bub))
                      (set! events (cons (.o iter: it slot: sl pipe: pp
                                             start-us: (%round-3 st)
                                             end-us:   (%round-3 en)
                                             wait-bubble-us: (%round-3 bub))
                                         events))
                      en))
                  (let lp ((it 0))
                    (when (fx< it iters)
                      (let* ((slot (fxmodulo it db))
                             (p-mte2 (if (fx> it 0) (vector-ref end-mte2 (fx- it 1)) 0.0))
                             (p-mte1 (if (fx> it 0) (vector-ref end-mte1 (fx- it 1)) 0.0))
                             (p-cube (if (fx> it 0) (vector-ref end-cube (fx- it 1)) 0.0))
                             (p-vec  (if (fx> it 0) (vector-ref end-vec  (fx- it 1)) 0.0))
                             (p-mte3 (if (fx> it 0) (vector-ref end-mte3 (fx- it 1)) 0.0))
                             (all-prev (if (fx> it 0)
                                         (flmax (flmax p-mte2 p-mte1) (flmax p-cube (flmax p-vec p-mte3)))
                                         0.0))
                             (dep-mte2 (cond
                                         (pipe-all? (if (fx> it 0) (fl+ all-prev pall-us) 0.0))
                                         ((fx>= it db) (fl+ (vector-ref end-mte1 (fx- it db)) edge-us))
                                         (else 0.0)))
                             (e-mte2   (record! it slot 'MTE2 p-mte2 dep-mte2 d-mte2 end-mte2))
                             (dep-mte1 (if pipe-all?
                                         (fl+ e-mte2 pall-us)
                                         (flmax (fl+ e-mte2 edge-us)
                                                (if (fx>= it db) (fl+ (vector-ref end-cube (fx- it db)) edge-us) 0.0))))
                             (e-mte1   (record! it slot 'MTE1 p-mte1 dep-mte1 d-mte1 end-mte1))
                             (dep-cube (fl+ e-mte1 edge-us))
                             (e-cube   (record! it slot 'Cube p-cube dep-cube d-cube end-cube))
                             (dep-vec  (if pipe-all?
                                         (fl+ e-cube pall-us)
                                         (flmax (fl+ e-cube cv-us)
                                                (if (fx>= it db) (fl+ (vector-ref end-mte3 (fx- it db)) edge-us) 0.0))))
                             (e-vec    (record! it slot 'Vector p-vec dep-vec d-vec end-vec))
                             (dep-mte3 (fl+ e-vec edge-us))
                             (_e-mte3  (record! it slot 'MTE3 p-mte3 dep-mte3 d-mte3 end-mte3)))
                        (set! busy-mte2 (fl+ busy-mte2 d-mte2))
                        (set! busy-mte1 (fl+ busy-mte1 d-mte1))
                        (set! busy-cube (fl+ busy-cube d-cube))
                        (set! busy-vec  (fl+ busy-vec  d-vec))
                        (set! busy-mte3 (fl+ busy-mte3 d-mte3))
                        (lp (fx+ it 1)))))
                  (let* ((tot-u    (flmax 0.001 (vector-ref end-mte3 (fx- iters 1))))
                         (serial-u (fl+ busy-mte2 (fl+ busy-mte1 (fl+ busy-cube (fl+ busy-vec busy-mte3)))))
                         (ov-pct   (%round-3 (flmin 100.0 (flmax 0.0 (fl* 100.0 (fl/ (fl- serial-u tot-u)
                                                                                     (flmax 0.001 serial-u)))))))
                         (aic-busy (fl+ busy-mte1 busy-cube))
                         (aiv-busy (fl+ busy-vec  busy-mte3))
                         (bal-rat  (%round-3 (fl/ (flmin aic-busy aiv-busy) (flmax 0.001 (flmax aic-busy aiv-busy)))))
                         (u-pct    (lambda (b) (%round-3 (flmin 100.0 (fl* 100.0 (fl/ b tot-u))))))
                         (utils    (list (cons 'MTE2   (u-pct busy-mte2))
                                         (cons 'MTE1   (u-pct busy-mte1))
                                         (cons 'Cube   (u-pct busy-cube))
                                         (cons 'Vector (u-pct busy-vec))
                                         (cons 'MTE3   (u-pct busy-mte3)))))
                    (.o admitted?: #t
                        reason: 'admitted
                        profile-id: prof-id
                        iterations: iters
                        double-buffer: db
                        sync-mode: smode
                        total-us: (%round-3 tot-u)
                        exposed-wait-bubble-us: (%round-3 bubble-sum)
                        overlap-efficiency-pct: ov-pct
                        aic-aiv-load-balance-ratio: bal-rat
                        pipe-utilizations: utils
                        sram-high-water-bytes: hw-alist
                        sram-overflow-pools: '()
                        timeline-events: (reverse events))))))))))))

;; ---------------------------------------------------------------------------
;; 4. Static CST-to-Gantt Exact Event-Graph Simulation (delegated to `pipe-dag.ss`)
;; ---------------------------------------------------------------------------

;; Derive a 5-pipe Gantt trace directly from any compiled S-Tile-Lang `c-node` CST!
;; Uses exact CST event-DAG extraction whenever the CST contains native NPU pipe ops,
;; falling back to parametric projection only for non-NPU/empty stub CSTs.
(def (simulate-c-tree-npu-5pipe-gantt
       (unit : c-node)
       iterations:    (iters : :fixnum := 4)
       double-buffer: (db : :fixnum := 2)
       tile-m:        (tm : :fixnum := 64)
       tile-n:        (tn : :fixnum := 64)
       tile-k:        (tk : :fixnum := 64)
       quant-dtype:   (qdt : :symbol := 'fp16)
       physics:       (physics-arg Ascend910BPhysics.))
  (let* ((physics    (if (object? physics-arg) physics-arg (resolve-npu-physics physics-arg)))
         (pipe-viols (c-tree-audit-npu-pipe-deadlock-report unit forbid-pipe-all?: #t))
         (has-pall?  (let lp ((vs pipe-viols))
                       (and (pair? vs) (or (eq? (caar vs) 'pipe-all-throughput-hazard) (lp (cdr vs))))))
         (dead-viols (filter (lambda (v) (not (eq? (car v) 'pipe-all-throughput-hazard))) pipe-viols))
         (pool-rep   (c-tree-audit-sram-pools unit pool-budgets: (.@ physics sram-pools-bytes) double-buffer: db)))
    (cond
      ((pair? dead-viols)
       (%rejected-gantt 'npu-pipe-deadlock-hazard (.@ physics profile-id) iters db 'directed-pingpong
                        (npu-sram-pool-report-pool-usage-bytes pool-rep)
                        (npu-sram-pool-report-overflow-pools pool-rep)))
      ((not (npu-sram-pool-report-admitted? pool-rep))
       (%rejected-gantt 'npu-sram-pool-overflow (.@ physics profile-id) iters db 'directed-pingpong
                        (npu-sram-pool-report-pool-usage-bytes pool-rep)
                        (npu-sram-pool-report-overflow-pools pool-rep)))
      (else
       (let* ((dag     (extract-c-tree-npu-event-dag unit))
              (has-ev? (let lp ((xs dag))
                         (and (pair? xs) (or (memq (caar xs) '(op cross-set cross-wait)) (lp (cdr xs)))))))
         (if has-ev?
           (simulate-extracted-cst-dag dag physics db (npu-sram-pool-report-pool-usage-bytes pool-rep))
           (simulate-npu-5pipe-gantt
             (hash ("iterations" iters)
                   ("double_buffer" db)
                   ("tile_m" tm) ("tile_n" tn) ("tile_k" tk)
                   ("quant_dtype" (symbol->string qdt))
                   ("aic_aiv_disaggregated" #t)
                   ("use_pipe_all" has-pall?))
             physics)))))))

;; ---------------------------------------------------------------------------
;; 5. Static CST Critical-Path Bottleneck Attribution
;; ---------------------------------------------------------------------------

(def (analyze-cst-npu-bottleneck rcpt)
  (if (not (.@ rcpt admitted?))
    (.o admitted?: #f
        dominant-pipe: 'None
        dominant-util-pct: 0.0
        bound-regime: (.@ rcpt reason)
        wait-bubble-ratio: 0.0
        recommendation: (if (eq? (.@ rcpt reason) 'npu-sram-pool-overflow)
                          'shrink-tile-or-disable-double-buffer
                          'fix-pipe-linear-contract))
    (let* ((utils  (.@ rcpt pipe-utilizations))
           (tot-u  (flmax 0.001 (exact->inexact (.@ rcpt total-us))))
           (bub-u  (exact->inexact (.@ rcpt exposed-wait-bubble-us)))
           (ov-pct (exact->inexact (.@ rcpt overlap-efficiency-pct)))
           (smode  (.@ rcpt sync-mode))
           (db     (.@ rcpt double-buffer))
           (bub-r  (%round-3 (fl/ bub-u tot-u)))
           (best   (let lp ((xs utils) (bp 'MTE2) (bu -1.0))
                     (if (null? xs)
                       (cons bp bu)
                       (let ((u (exact->inexact (cdar xs))))
                         (if (fl> u bu) (lp (cdr xs) (caar xs) u) (lp (cdr xs) bp bu))))))
           (dom-p  (car best))
           (dom-u  (%round-3 (cdr best)))
           (regime (cond
                     ((eq? smode 'pipe-all-barrier) 'sync-barrier-bound)
                     ((and (eq? smode 'aic-aiv-workspace-pingpong) (fl< ov-pct 5.0) (fl< dom-u 45.0))
                      'cross-core-sync-bound)
                     ((and (fl>= ov-pct 25.0) (fl>= dom-u 55.0))
                      (case dom-p
                        ((MTE2)   'hbm-bandwidth-bound)
                        ((MTE1)   'l1-bandwidth-bound)
                        ((Cube)   'cube-compute-bound)
                        ((Vector) 'vector-aiv-bound)
                        ((MTE3)   'writeback-bandwidth-bound)
                        (else     'balanced-overlap)))
                     (else
                      (case dom-p
                        ((MTE2)   'hbm-bandwidth-bound)
                        ((MTE1)   'l1-bandwidth-bound)
                        ((Cube)   'cube-compute-bound)
                        ((Vector) 'vector-aiv-bound)
                        ((MTE3)   'writeback-bandwidth-bound)
                        (else     'balanced-overlap)))))
           (rec    (cond
                     ((eq? smode 'pipe-all-barrier) 'remove-pipe-all)
                     ((eq? regime 'cross-core-sync-bound) 'fuse-aic-aiv-small-tile)
                     ((and (fx= db 1) (fl< ov-pct 15.0)) 'enable-double-buffer)
                     ((and (eq? dom-p 'MTE2) (fl< ov-pct 25.0)) 'widen-tile-k)
                     ((and (fl< ov-pct 15.0) (fx< (.@ rcpt iterations) 8)) 'increase-k-tiles)
                     (else 'admitted-balanced))))
      (.o admitted?: #t
          dominant-pipe: (if (eq? smode 'pipe-all-barrier) 'Sync dom-p)
          dominant-util-pct: dom-u
          bound-regime: regime
          wait-bubble-ratio: bub-r
          recommendation: rec))))

(def (certify-npu-cst
       (cst0 : c-node)
       physics:          (phys Ascend910BPhysics.)
       double-buffer:    (db : :fixnum := 2)
       quant-dtype:      (qdt : :symbol := 'fp16)
       ub-ceiling-bytes: (ub-ceil #f))
  (let* ((v-ok?    (begin (c-tree-validate! cst0) #t))
         (ulp-ok?  (c-tree-audit-0ulp-clean? cst0))
         (pipe-rep (c-tree-audit-npu-pipe-deadlock-report cst0 forbid-pipe-all?: #t))
         (pipe-ok? (null? pipe-rep))
         (hyg-rep  (c-tree-audit-npu-hygiene-report cst0))
         (hyg-ok?  (null? hyg-rep))
         (pool-rep (c-tree-audit-sram-pools cst0
                     pool-budgets: (.@ phys sram-pools-bytes)
                     double-buffer: db))
         (ub-pk    (let ((u (assq 'ub (npu-sram-pool-report-pool-usage-bytes pool-rep))))
                     (if u (cdr u) 0)))
         (sram-ok? (and (npu-sram-pool-report-admitted? pool-rep)
                        (or (not ub-ceil) (fx<= ub-pk ub-ceil))))
         (gantt0   (simulate-c-tree-npu-5pipe-gantt cst0
                     double-buffer: db quant-dtype: qdt physics: phys))
         (g-ok?    (.@ gantt0 admitted?))
         (bneck0   (analyze-cst-npu-bottleneck gantt0))
         (met0     (extract-c-tree-cst-metrics cst0))
         (adm?     (and v-ok? ulp-ok? pipe-ok? hyg-ok? sram-ok? g-ok?))
         (why      (cond (adm?           'admitted)
                         ((not hyg-ok?)  'npu-hygiene-trap-rejected)
                         ((not sram-ok?) 'npu-sram-pool-overflow)
                         ((not pipe-ok?) 'npu-pipe-deadlock-hazard)
                         ((not ulp-ok?)  'ulp-safety-violation)
                         (else           (.@ gantt0 reason)))))
    (.cc ReceiptBase.
         receipt-kind:       'npu-certification
         admitted?:          adm?
         reason:             why
         cst:                cst0
         valid-cst?:         v-ok?
         zero-ulp-safe?:     ulp-ok?
         pipe-safe?:         pipe-ok?
         pipe-violations:    pipe-rep
         hygiene-clean?:     hyg-ok?
         hygiene-violations: hyg-rep
         sram-safe?:         sram-ok?
         sram-report:        pool-rep
         ub-peak-bytes:      ub-pk
         gantt:              gantt0
         bottleneck:         bneck0
         cst-metrics:        met0)))

(def (certify-npu-kernel-ast
       ast
       physics:          (phys Ascend910BPhysics.)
       double-buffer:    (db : :fixnum := 2)
       quant-dtype:      (qdt : :symbol := 'fp16)
       ub-ceiling-bytes: (ub-ceil #f))
  (certify-npu-cst (tile-kernel-ast->c-tree "ascend" ast)
    physics: phys double-buffer: db quant-dtype: qdt ub-ceiling-bytes: ub-ceil))

(def (npu-bottleneck-report->hash rep)
  (hash ("admitted"          (.@ rep admitted?))
        ("dominant_pipe"     (symbol->string (.@ rep dominant-pipe)))
        ("dominant_util_pct" (.@ rep dominant-util-pct))
        ("bound_regime"      (symbol->string (.@ rep bound-regime)))
        ("wait_bubble_ratio" (.@ rep wait-bubble-ratio))
        ("recommendation"    (symbol->string (.@ rep recommendation)))))

(def (%alist->str-hash al)
  (let ((ht (make-hash-table)))
    (for-each (lambda (p) (hash-put! ht (symbol->string (car p)) (cdr p))) al)
    ht))

(def (npu-pipe-gantt-receipt->hash rcpt)
  (hash ("admitted"                   (.@ rcpt admitted?))
        ("reason"                     (symbol->string (.@ rcpt reason)))
        ("profile_id"                 (symbol->string (.@ rcpt profile-id)))
        ("iterations"                 (.@ rcpt iterations))
        ("double_buffer"              (.@ rcpt double-buffer))
        ("sync_mode"                  (symbol->string (.@ rcpt sync-mode)))
        ("total_us"                   (.@ rcpt total-us))
        ("exposed_wait_bubble_us"     (.@ rcpt exposed-wait-bubble-us))
        ("overlap_efficiency_pct"     (.@ rcpt overlap-efficiency-pct))
        ("aic_aiv_load_balance_ratio" (.@ rcpt aic-aiv-load-balance-ratio))
        ("bottleneck"                 (npu-bottleneck-report->hash (analyze-cst-npu-bottleneck rcpt)))
        ("pipe_utilizations"          (%alist->str-hash (.@ rcpt pipe-utilizations)))
        ("sram_high_water_bytes"      (%alist->str-hash (.@ rcpt sram-high-water-bytes)))
        ("sram_overflow_pools"
         (map (lambda (ov)
                (hash ("pool" (symbol->string (car ov)))
                      ("used_bytes" (cadr ov))
                      ("budget_bytes" (caddr ov))))
              (.@ rcpt sram-overflow-pools)))
        ("timeline_events"
         (map (lambda (ev)
                (hash ("iter" (.@ ev iter))
                      ("slot" (.@ ev slot))
                      ("pipe" (symbol->string (.@ ev pipe)))
                      ("start_us" (.@ ev start-us))
                      ("end_us" (.@ ev end-us))
                      ("wait_bubble_us" (.@ ev wait-bubble-us))))
              (.@ rcpt timeline-events)))))

(for-each force-object
          (list PlainListType NpuGanttEventContract NpuPipeGanttReceiptContract))
