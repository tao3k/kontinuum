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

(import (only-in :std/encoding/json/util json->alist)
        :std/list/walist
        (only-in :clan/poo/object .def .o .@ .cc .has? object? force-object)
        (only-in :clan/poo/type define-type Type. Record Symbol Bool List)
        (only-in :clan/poo/number Real)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/npu-audit)

(export
  NpuPhysicsBase.
  Ascend910BPhysics.
  Ascend910CPhysics.
  TpuV5ePhysics.
  Xdna2Physics.
  all-npu-physics-profiles
  resolve-npu-physics
  NpuGanttEventContract
  NpuPipeGanttReceiptContract
  extract-c-tree-npu-event-dag
  simulate-npu-5pipe-gantt
  simulate-c-tree-npu-5pipe-gantt
  npu-pipe-gantt-receipt->hash)

(declare (block) (standard-bindings) (extended-bindings))

;; ---------------------------------------------------------------------------
;; 1. Composable Multi-SKU NPU Physics Prototype Family (POO `.cc` & JSON ready)
;; ---------------------------------------------------------------------------

(.def (NpuPhysicsBase. self [])
  profile-id:         'npu-generic
  sram-pools-bytes:   +c-npu-910b-sram-pools-bytes+
  hbm-bw-gbps:        1600.0
  l1-bw-gbps:         8000.0
  ub-bw-gbps:         6400.0
  cube-tflops:        280.0
  vec-tflops:         35.0
  aic-to-aiv-ratio:   2
  flag-sync-us:       0.004
  cross-core-sync-us: 0.08
  pipe-all-drain-us:  0.45)

(.def (Ascend910BPhysics. self [NpuPhysicsBase.])
  profile-id:         'ascend-910b
  sram-pools-bytes:   +c-npu-910b-sram-pools-bytes+
  hbm-bw-gbps:        1600.0
  l1-bw-gbps:         8000.0
  ub-bw-gbps:         6400.0
  cube-tflops:        280.0
  vec-tflops:         35.0
  aic-to-aiv-ratio:   2)

(.def (Ascend910CPhysics. self [NpuPhysicsBase.])
  profile-id:         'ascend-910c
  sram-pools-bytes:   '((ub . 262144) (l1 . 1048576) (l0a . 65536) (l0b . 65536) (l0c . 262144))
  hbm-bw-gbps:        3200.0
  l1-bw-gbps:         16000.0
  ub-bw-gbps:         12800.0
  cube-tflops:        750.0
  vec-tflops:         80.0
  aic-to-aiv-ratio:   2)

(.def (TpuV5ePhysics. self [NpuPhysicsBase.])
  profile-id:         'tpu-v5e
  sram-pools-bytes:   '((ub . 1048576) (l1 . 2097152) (l0a . 131072) (l0b . 131072) (l0c . 262144))
  hbm-bw-gbps:        819.0
  l1-bw-gbps:         6400.0
  ub-bw-gbps:         4800.0
  cube-tflops:        197.0
  vec-tflops:         25.0
  aic-to-aiv-ratio:   1)

(.def (Xdna2Physics. self [NpuPhysicsBase.])
  profile-id:         'xdna2
  sram-pools-bytes:   '((ub . 65536) (l1 . 524288) (l0a . 32768) (l0b . 32768) (l0c . 65536))
  hbm-bw-gbps:        256.0
  l1-bw-gbps:         2048.0
  ub-bw-gbps:         1536.0
  cube-tflops:        50.0
  vec-tflops:         12.0
  aic-to-aiv-ratio:   1)

(def (all-npu-physics-profiles)
  (list Ascend910BPhysics. Ascend910CPhysics. TpuV5ePhysics. Xdna2Physics.))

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

(def (%obj? v) => :boolean
  (or (hash-table? v) (WAList? v) (and (list? v) (or (null? v) (pair? (car v))))))

(def %gantt-miss (gensym 'gantt-miss))

(def (%get tbl (kstr : :string) (ksym : :symbol) default)
  (cond
    ((WAList? tbl)
     (let* ((al (json->alist tbl)) (p1 (assoc kstr al)))
       (if p1 (cdr p1) (let ((p2 (assq ksym al))) (if p2 (cdr p2) default)))))
    ((hash-table? tbl)
     (let ((v1 (hash-ref tbl kstr %gantt-miss)))
       (if (not (eq? v1 %gantt-miss)) v1 (hash-ref tbl ksym default))))
    ((list? tbl)
     (let ((p1 (assoc kstr tbl)))
       (if p1 (cdr p1) (let ((p2 (assq ksym tbl))) (if p2 (cdr p2) default)))))
    (else default)))

(def (%to-sym v default)
  (cond ((symbol? v) v)
        ((and (string? v) (fx> (string-length v) 0)) (string->symbol v))
        (else default)))

(def (%round-3 (v : :flonum)) => :flonum
  (:- (fl/ (flround (fl* v 1000.0)) 1000.0) :flonum))

(def (%dtype-weight-bytes (dt : :symbol)) => :flonum
  (case dt
    ((q2_lm64)          0.28125)
    ((q4_0 q4_k iq4_xs) 0.5625)
    ((q8_0 int8)        1.0)
    ((fp16 bf16)        2.0)
    (else               4.0)))

(def (%merge-sram-override base-pools ov)
  (if (not (%obj? ov))
    base-pools
    (map (lambda (kv)
           (let* ((p (car kv))
                  (v (%get ov (symbol->string p) p (cdr kv))))
             (cons p (if (and (fixnum? v) (fx> v 0)) v (cdr kv)))))
         base-pools)))

;; Resolve a named NPU SKU physics prototype and optionally apply L1 Dynamic
;; Config overrides via `.cc` (fail-closed on unknown profile names).
(def (resolve-npu-physics profile-id (override #f))
  (let* ((psym (cond ((object? profile-id) #f)
                     ((symbol? profile-id) profile-id)
                     ((string? profile-id) (string->symbol profile-id))
                     (else (error "resolve-npu-physics: profile-id must be symbol, string, or physics object" profile-id))))
         (base (cond
                 ((object? profile-id) profile-id)
                 ((eq? psym 'ascend-910b) Ascend910BPhysics.)
                 ((eq? psym 'ascend-910c) Ascend910CPhysics.)
                 ((eq? psym 'tpu-v5e)     TpuV5ePhysics.)
                 ((eq? psym 'xdna2)       Xdna2Physics.)
                 ((eq? psym 'npu-generic) NpuPhysicsBase.)
                 (else (error "resolve-npu-physics: unknown NPU SKU profile" profile-id)))))
    (if (not (%obj? override))
      base
      (let* ((hbm  (%get override "hbm_bw_gbps"        'hbm-bw-gbps        (.@ base hbm-bw-gbps)))
             (l1b  (%get override "l1_bw_gbps"         'l1-bw-gbps         (.@ base l1-bw-gbps)))
             (ubb  (%get override "ub_bw_gbps"         'ub-bw-gbps         (.@ base ub-bw-gbps)))
             (ctf  (%get override "cube_tflops"        'cube-tflops        (.@ base cube-tflops)))
             (vtf  (%get override "vec_tflops"         'vec-tflops         (.@ base vec-tflops)))
             (rat  (%get override "aic_to_aiv_ratio"   'aic-to-aiv-ratio   (.@ base aic-to-aiv-ratio)))
             (flg  (%get override "flag_sync_us"       'flag-sync-us       (.@ base flag-sync-us)))
             (xcs  (%get override "cross_core_sync_us" 'cross-core-sync-us (.@ base cross-core-sync-us)))
             (pdr  (%get override "pipe_all_drain_us"  'pipe-all-drain-us  (.@ base pipe-all-drain-us)))
             (sp0  (%get override "sram_pools_bytes"   'sram-pools-bytes   #f))
             (sp   (%merge-sram-override (.@ base sram-pools-bytes) sp0)))
        (.cc base
             sram-pools-bytes:   sp
             hbm-bw-gbps:        (if (and (real? hbm) (> hbm 0)) (exact->inexact hbm) (.@ base hbm-bw-gbps))
             l1-bw-gbps:         (if (and (real? l1b) (> l1b 0)) (exact->inexact l1b) (.@ base l1-bw-gbps))
             ub-bw-gbps:         (if (and (real? ubb) (> ubb 0)) (exact->inexact ubb) (.@ base ub-bw-gbps))
             cube-tflops:        (if (and (real? ctf) (> ctf 0)) (exact->inexact ctf) (.@ base cube-tflops))
             vec-tflops:         (if (and (real? vtf) (> vtf 0)) (exact->inexact vtf) (.@ base vec-tflops))
             aic-to-aiv-ratio:   (if (and (fixnum? rat) (fx>= rat 1)) rat (.@ base aic-to-aiv-ratio))
             flag-sync-us:       (if (and (real? flg) (>= flg 0)) (exact->inexact flg) (.@ base flag-sync-us))
             cross-core-sync-us: (if (and (real? xcs) (>= xcs 0)) (exact->inexact xcs) (.@ base cross-core-sync-us))
             pipe-all-drain-us:  (if (and (real? pdr) (>= pdr 0)) (exact->inexact pdr) (.@ base pipe-all-drain-us)))))))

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
;; 4. Static CST-to-Gantt Exact Event-Graph Extractor
;;    Directly extracts hardware ops + directed SetFlag/WaitFlag/CrossCore/PIPE_ALL
;;    edges from any compiled `c-node` CST and simulates exact critical-path timing.
;; ---------------------------------------------------------------------------

(def (%cst-first-child cs fname)
  (let ((f (c-find-field cs fname)))
    (and f (pair? (c-field-children f)) (car (c-field-children f)))))

(def (%cst-callee node)
  (and (c-node-of? node 'CallExpr)
       (let ((c0 (%cst-first-child (c-node-children node) 'callee)))
         (cond ((c-node-of? c0 'IdentExpr) (c-field-first-sym (c-find-field (c-node-children c0) 'name)))
               ((c-tok? c0) (string->symbol (c-tok-lexeme c0)))
               (else #f)))))

(def (%cst-args node)
  (if (c-node-of? node 'CallExpr)
    (let lp ((cs (c-node-children node)) (acc '()))
      (cond ((null? cs) (reverse acc))
            ((and (c-field-of? (car cs) 'argument) (pair? (c-field-children (car cs))))
             (lp (cdr cs) (cons (car (c-field-children (car cs))) acc)))
            (else (lp (cdr cs) acc))))
    '()))

(def (%cst-arg-sym n)
  (cond ((c-node-of? n 'IdentExpr) (c-field-first-sym (c-find-field (c-node-children n) 'name)))
        ((c-node-of? n 'GroupedExpr)
         (let ((x (%cst-first-child (c-node-children n) 'expr))) (and x (%cst-arg-sym x))))
        ((c-tok? n) (string->symbol (c-tok-lexeme n)))
        (else #f)))

(def (%cst-parse-uint s)
  (let ((n (string-length s)))
    (let lp ((i 0) (acc 0))
      (if (fx>= i n)
        acc
        (let ((cp (char->integer (string-ref s i))))
          (if (and (fx>= cp 48) (fx<= cp 57))
            (lp (fx+ i 1) (fx+ (fx* acc 10) (fx- cp 48)))
            acc))))))

(def (%cst-arg-int n default)
  (cond ((c-node-of? n 'NumberExpr)
         (let ((lx (c-field-first-lex (c-find-field (c-node-children n) 'value))))
           (if lx (%cst-parse-uint lx) default)))
        ((c-node-of? n 'GroupedExpr)
         (let ((x (%cst-first-child (c-node-children n) 'expr))) (if x (%cst-arg-int x default) default)))
        (else default)))

(def (%pipe-sym->track s)
  (case s
    ((PIPE_MTE2) 'MTE2)
    ((PIPE_MTE1) 'MTE1)
    ((PIPE_M)    'Cube)
    ((PIPE_V)    'Vector)
    ((PIPE_MTE3 PIPE_FIX) 'MTE3)
    (else #f)))

(def (%sym-has-prefix? sym (pfx : :string)) => :boolean
  (if (not (symbol? sym))
    #f
    (let ((s (symbol->string sym)) (n (string-length pfx)))
      (and (fx>= (string-length s) n) (string=? (substring s 0 n) pfx)))))

(def (%cst-vec-op? callee) => :boolean
  (if (memq callee '(Add Sub Mul Div Exp Silu ReduceMax ReduceSum ShiftRight BitwiseAnd Cast
                     kont_npu_vec_add kont_npu_vec_mul kont_npu_vec_exp kont_npu_vec_silu
                     kont_npu_vec_reduce_max kont_npu_vec_reduce_sum))
    #t #f))

;; Walk a compiled `c-node` CST and extract an ordered list of NPU hardware DAG events:
;;   (op 'MTE2 bytes) | (op 'MTE1 bytes) | (op 'Cube flops) | (op 'Vector elems) | (op 'MTE3 bytes)
;;   (set-flag src-track dst-track ev) | (wait-flag src-track dst-track ev)
;;   (cross-set flag-id) | (cross-wait flag-id) | (pipe-all)
(def (extract-c-tree-npu-event-dag (unit : c-node)) => :list
  (let ((acc '()))
    (def (emit! ev) (set! acc (cons ev acc)))
    (def (walk x)
      (cond
        ((c-node-of? x 'CallExpr)
         (let ((callee (%cst-callee x))
               (args   (%cst-args x)))
           (cond
             ((and (eq? callee 'SetFlag) (fx>= (length args) 3))
              (let ((st (%pipe-sym->track (%cst-arg-sym (car args))))
                    (dt (%pipe-sym->track (%cst-arg-sym (cadr args))))
                    (ev (%cst-arg-int (caddr args) 0)))
                (when (and st dt) (emit! (list 'set-flag st dt ev)))))
             ((and (eq? callee 'WaitFlag) (fx>= (length args) 3))
              (let ((st (%pipe-sym->track (%cst-arg-sym (car args))))
                    (dt (%pipe-sym->track (%cst-arg-sym (cadr args))))
                    (ev (%cst-arg-int (caddr args) 0)))
                (when (and st dt) (emit! (list 'wait-flag st dt ev)))))
             ((and (eq? callee 'CrossCoreSetFlag) (fx>= (length args) 2))
              (emit! (list 'cross-set (%cst-arg-int (cadr args) 0))))
             ((and (eq? callee 'CrossCoreWaitFlag) (fx>= (length args) 2))
              (emit! (list 'cross-wait (%cst-arg-int (cadr args) 0))))
             ((and (eq? callee 'pipe_barrier) (pair? args) (eq? (%cst-arg-sym (car args)) 'PIPE_ALL))
              (emit! '(pipe-all)))
             ((and (memq callee '(DataCopyPad DataCopy)) (fx>= (length args) 3))
              (let* ((src-s (%cst-arg-sym (cadr args)))
                     (bytes (fxmax 32 (%cst-arg-int (caddr args) 4096)))
                     (trk   (if (%sym-has-prefix? src-s "ub_") 'MTE3 'MTE2)))
                (emit! (list 'op trk bytes))))
             ((and (eq? callee 'LoadData2D) (fx>= (length args) 3))
              (emit! (list 'op 'MTE1 (fxmax 32 (%cst-arg-int (caddr args) 4096)))))
             ((and (eq? callee 'Mmad) (fx>= (length args) 6))
              (let ((m (fxmax 16 (%cst-arg-int (list-ref args 3) 64)))
                    (k (fxmax 16 (%cst-arg-int (list-ref args 4) 64)))
                    (n (fxmax 16 (%cst-arg-int (list-ref args 5) 64))))
                (emit! (list 'op 'Cube (fx* 2 (fx* m (fx* k n)))))))
             ((and (eq? callee 'Fixpipe) (fx>= (length args) 3))
              (emit! (list 'op 'MTE3 (fxmax 32 (%cst-arg-int (caddr args) 4096)))))
             ((%cst-vec-op? callee)
              (let ((cnt (if (fx>= (length args) 3) (fxmax 16 (%cst-arg-int (caddr args) 1024)) 1024)))
                (emit! (list 'op 'Vector cnt)))))
           (for-each walk (c-node-children x))))
        ((c-node? x)  (for-each walk (c-node-children x)))
        ((c-field? x) (for-each walk (c-field-children x)))))
    (walk unit)
    (reverse acc)))

(def (%simulate-extracted-cst-dag dag physics (db : :fixnum) (hw-alist : :list))
  (let* ((prof-id  (if (.has? physics profile-id) (.@ physics profile-id) 'ascend-910b))
         (hbm-bw   (flmax 10.0  (exact->inexact (.@ physics hbm-bw-gbps))))
         (l1-bw    (flmax 50.0  (exact->inexact (.@ physics l1-bw-gbps))))
         (ub-bw    (flmax 50.0  (exact->inexact (.@ physics ub-bw-gbps))))
         (cube-tf  (flmax 1.0   (exact->inexact (.@ physics cube-tflops))))
         (vec-tf   (flmax 0.5   (exact->inexact (.@ physics vec-tflops))))
         (aiv-cnt  (exact->inexact (fxmax 1 (.@ physics aic-to-aiv-ratio))))
         (flag-us  (exact->inexact (.@ physics flag-sync-us)))
         (xc-us    (exact->inexact (.@ physics cross-core-sync-us)))
         (pall-us  (exact->inexact (.@ physics pipe-all-drain-us)))
         (free-t   (make-hash-table-eq))
         (wait-t   (make-hash-table-eq))
         (busy-t   (make-hash-table-eq))
         (flag-t   (make-hash-table))
         (cross-t  (make-hash-table))
         (events   '())
         (bubble-sum 0.0)
         (has-pall? #f)
         (has-xc?   #f)
         (seq-idx   0))
    (for-each (lambda (p)
                (hash-put! free-t p 0.0)
                (hash-put! wait-t p 0.0)
                (hash-put! busy-t p 0.0))
              '(MTE2 MTE1 Cube Vector MTE3))
    (def (op-dur trk mag)
      (case trk
        ((MTE2)   (flmax 0.005 (fl/ (exact->inexact mag) (fl* hbm-bw 1000.0))))
        ((MTE1)   (flmax 0.005 (fl/ (exact->inexact mag) (fl* l1-bw  1000.0))))
        ((Cube)   (flmax 0.005 (fl/ (exact->inexact mag) (fl* cube-tf 1.0e6))))
        ((Vector) (flmax 0.005 (flmax (fl/ (fl* 6.0 (exact->inexact mag)) (fl* (fl* vec-tf aiv-cnt) 1.0e6))
                                      (fl/ (fl* 4.0 (exact->inexact mag)) (fl* ub-bw 1000.0)))))
        ((MTE3)   (flmax 0.005 (fl/ (exact->inexact mag) (fl* hbm-bw 1000.0))))
        (else 0.005)))
    (def (max-all-free)
      (let lp ((ps '(MTE2 MTE1 Cube Vector MTE3)) (m 0.0))
        (if (null? ps) m (lp (cdr ps) (flmax m (hash-ref free-t (car ps) 0.0))))))
    (for-each
      (lambda (item)
        (case (car item)
          ((op)
           (let* ((trk (cadr item))
                  (mag (caddr item))
                  (pf  (hash-ref free-t trk 0.0))
                  (dr  (hash-ref wait-t trk 0.0))
                  (st  (flmax pf dr))
                  (dur (op-dur trk mag))
                  (en  (fl+ st dur))
                  (bub (flmax 0.0 (fl- st pf))))
             (hash-put! free-t trk en)
             (hash-put! busy-t trk (fl+ (hash-ref busy-t trk 0.0) dur))
             (set! bubble-sum (fl+ bubble-sum bub))
             (set! events (cons (.o iter: seq-idx slot: (fxmodulo seq-idx db) pipe: trk
                                    start-us: (%round-3 st)
                                    end-us:   (%round-3 en)
                                    wait-bubble-us: (%round-3 bub))
                                events))
             (set! seq-idx (fx+ seq-idx 1))))
          ((set-flag)
           (let* ((st (cadr item)) (dt (caddr item)) (ev (cadddr item))
                  (k  (list st dt ev))
                  (t  (fl+ (hash-ref free-t st 0.0) flag-us)))
             (hash-put! flag-t k t)))
          ((wait-flag)
           (let* ((st (cadr item)) (dt (caddr item)) (ev (cadddr item))
                  (k  (list st dt ev))
                  (t  (hash-ref flag-t k 0.0)))
             (hash-put! wait-t dt (flmax (hash-ref wait-t dt 0.0) t))))
          ((cross-set)
           (set! has-xc? #t)
           (let* ((fid (cadr item))
                  (t   (fl+ (flmax (hash-ref free-t 'Cube 0.0) (hash-ref free-t 'MTE3 0.0)) xc-us)))
             (hash-put! cross-t fid t)))
          ((cross-wait)
           (set! has-xc? #t)
           (let* ((fid (cadr item))
                  (t   (hash-ref cross-t fid 0.0)))
             (for-each (lambda (p) (hash-put! wait-t p (flmax (hash-ref wait-t p 0.0) t)))
                       '(MTE2 Vector MTE3))))
          ((pipe-all)
           (set! has-pall? #t)
           (let ((t (fl+ (max-all-free) pall-us)))
             (for-each (lambda (p) (hash-put! wait-t p (flmax (hash-ref wait-t p 0.0) t)))
                       '(MTE2 MTE1 Cube Vector MTE3))))))
      dag)
    (let* ((tot-u    (flmax 0.001 (max-all-free)))
           (b-mte2   (hash-ref busy-t 'MTE2   0.0))
           (b-mte1   (hash-ref busy-t 'MTE1   0.0))
           (b-cube   (hash-ref busy-t 'Cube   0.0))
           (b-vec    (hash-ref busy-t 'Vector 0.0))
           (b-mte3   (hash-ref busy-t 'MTE3   0.0))
           (serial-u (fl+ b-mte2 (fl+ b-mte1 (fl+ b-cube (fl+ b-vec b-mte3)))))
           (ov-pct   (%round-3 (flmin 100.0 (flmax 0.0 (fl* 100.0 (fl/ (fl- serial-u tot-u)
                                                                       (flmax 0.001 serial-u)))))))
           (aic-busy (fl+ b-mte1 b-cube))
           (aiv-busy (fl+ b-vec  b-mte3))
           (bal-rat  (%round-3 (fl/ (flmin aic-busy aiv-busy) (flmax 0.001 (flmax aic-busy aiv-busy)))))
           (u-pct    (lambda (b) (%round-3 (flmin 100.0 (fl* 100.0 (fl/ b tot-u))))))
           (smode    (cond (has-pall? 'pipe-all-barrier)
                           (has-xc?   'aic-aiv-workspace-pingpong)
                           (else      'directed-pingpong))))
      (.o admitted?: #t
          reason: 'admitted
          profile-id: prof-id
          iterations: (fxmax 1 seq-idx)
          double-buffer: db
          sync-mode: smode
          total-us: (%round-3 tot-u)
          exposed-wait-bubble-us: (%round-3 bubble-sum)
          overlap-efficiency-pct: ov-pct
          aic-aiv-load-balance-ratio: bal-rat
          pipe-utilizations: (list (cons 'MTE2   (u-pct b-mte2))
                                   (cons 'MTE1   (u-pct b-mte1))
                                   (cons 'Cube   (u-pct b-cube))
                                   (cons 'Vector (u-pct b-vec))
                                   (cons 'MTE3   (u-pct b-mte3)))
          sram-high-water-bytes: hw-alist
          sram-overflow-pools: '()
          timeline-events: (reverse events)))))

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
              (has-op? (let lp ((xs dag))
                         (and (pair? xs) (or (eq? (caar xs) 'op) (lp (cdr xs)))))))
         (if has-op?
           (%simulate-extracted-cst-dag dag physics db (npu-sram-pool-report-pool-usage-bytes pool-rep))
           (simulate-npu-5pipe-gantt
             (hash ("iterations" iters)
                   ("double_buffer" db)
                   ("tile_m" tm) ("tile_n" tn) ("tile_k" tk)
                   ("quant_dtype" (symbol->string qdt))
                   ("aic_aiv_disaggregated" #t)
                   ("use_pipe_all" has-pall?))
             physics)))))))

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
          (list NpuPhysicsBase. Ascend910BPhysics. Ascend910CPhysics. TpuV5ePhysics. Xdna2Physics.
                PlainListType NpuGanttEventContract NpuPipeGanttReceiptContract))
