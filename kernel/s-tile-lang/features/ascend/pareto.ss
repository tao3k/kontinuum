;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Certified Multi-SKU Pareto Tile Auto-Tuner (`kernel/s-tile-lang/npu-pareto.ss`).
;;;
;;; Mechanically certified by `dev/proofs/lean/STileLangNpuPipeSafety.lean`
;;; (`pareto_selector_sound`, `pareto_selector_dominant`,
;;;  `amdahl_disaggregation_pipelined_crossover`,
;;;  `amdahl_disaggregation_single_wave_crossover`):
;;;   - Searches a finite fractal-16 tile lattice `(tm, tn, tk, double-buffer, disagg?)`
;;;     for any workload `(M, N, K, quant_dtype, epilogue_vec)` and any NPU SKU
;;;     physics profile (`Ascend 910B`, `Ascend 910C`, `TPU v5e`, `XDNA2`, or `.cc`
;;;     L1 dynamic config).
;;;   - Compiles REAL S-Tile-Lang Ping-Pong K-Loop `c-node` CSTs for every
;;;     candidate, enforces static 0-ULP + linear pipe deadlock-free + 5-pool SRAM
;;;     zero-overflow redlines, and ranks admitted candidates strictly by real
;;;     CST-extracted 5-Pipe Event-DAG makespan.
;;;   - Computes an explicit Amdahl `1 AIC : 2 AIV` crossover witness comparing
;;;     best fused vs best disaggregated admitted schedules.
;;;
;;; Strictly ZERO C/FFI, ZERO `eval`, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .o .@ .call .cc .has? object?)
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c/npu-audit
        "../../lowering.ss"
        "../../receipt-base.ss"
        "../../pipe-loop.ss"
        "../../target-physics.ss"
        "../../pipe-gantt.ss"
        "../../sram-lifetime.ss"
        "../../tail-split.ss")

(export
  +default-npu-pareto-tile-lattice+
  auto-tune-npu-tile-schedule
  npu-pareto-receipt->hash)

(declare (block) (standard-bindings) (extended-bindings))

(def +default-npu-pareto-tile-lattice+
  '((16 16 32)
    (16 32 64)
    (32 32 64)
    (32 64 64)
    (64 64 64)
    (64 64 128)
    (64 128 64)))

(def (%pareto-obj? v) => :boolean (npu-config-obj? v))
(def (%pareto-get tbl (kstr : :string) (ksym : :symbol) default) (npu-config-get tbl kstr ksym default))
(def (%pareto-sym v default) (npu-config-sym v default))

(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))

(def (%round-3 (v : :flonum)) => :flonum (npu-round-3 v))

(def (%candidate-sram-lifetime-plan (tm : :fixnum) (tn : :fixnum) (tk : :fixnum)
                                    (db : :fixnum) (qdt : :symbol) physics)
  (let* ((bits    (quant-dtype->bits qdt))
         (a-bytes (fx* (fx* tm tk) 2))
         (b-bytes (fx* (fx* tn tk) 2))
         (q-bytes (fxmax 32 (fxquotient (fx* (fx* tn tk) bits) 8)))
         (c-bytes (fx* (fx* tm tn) 4))
         (caps    (if (.has? physics sram-pools-bytes)
                    (map (lambda (p)
                           (if (eq? (car p) 'ub)
                             (cons 'ub (fxmin (cdr p) 180224))
                             p))
                         (.@ physics sram-pools-bytes))
                    +default-sram-lifetime-caps+))
         (bufs    (append
                    ;; Phase [0, 1]: Prologue quant unpack in UB (dies before epilogue!)
                    (if (fx< bits 16)
                      (list (make-checked-sram-live-buf 'ub_qraw 'ub q-bytes 0 1 double-buffer: db)
                            (make-checked-sram-live-buf 'ub_wf16 'ub b-bytes 0 1 double-buffer: db))
                      '())
                    ;; Phase [1, 3]: Mainloop L1 / L0A / L0B / L0C
                    (list (make-checked-sram-live-buf 'l1_a    'l1  a-bytes 1 3 double-buffer: db)
                          (make-checked-sram-live-buf 'l1_b    'l1  b-bytes 1 3 double-buffer: db)
                          (make-checked-sram-live-buf 'l0a_buf 'l0a a-bytes 1 3 double-buffer: db)
                          (make-checked-sram-live-buf 'l0b_buf 'l0b b-bytes 1 3 double-buffer: db)
                          (make-checked-sram-live-buf 'l0c_acc 'l0c c-bytes 1 4 double-buffer: 1))
                    ;; Phase [4, 5]: In-place Epilogue UB (reuses Prologue UB offsets cleanly!)
                    (list (make-checked-sram-live-buf 'ub_out  'ub c-bytes 4 5 double-buffer: db)))))
    (plan-sram-lifetimes bufs pool-caps: caps)))

(def (%evaluate-candidate
       (tm0 : :fixnum) (tn0 : :fixnum) (tk0 : :fixnum)
       (db0 : :fixnum) (disagg0? : :boolean)
       (m0 : :fixnum) (n0 : :fixnum) (k0 : :fixnum)
       (qdt : :symbol) epilogue-vec physics
       microarch-exact?: (mexact? : :boolean := #f))
  (let* ((tsplit     (plan-gemm-tail-split m0 n0 k0 tm0 tn0 tk0))
         (full-k     (fxmax 1 (.@ tsplit total-k-tiles)))
         (kt0        (fxmin 16 full-k))
         (k-scale    (fl/ (exact->inexact full-k) (exact->inexact kt0)))
         (grid-cnt   (fxmax 1 (.@ tsplit total-grid-tiles)))
         (sim-w      (fxmin 8 grid-cnt))
         (wave-scale (fl/ (exact->inexact grid-cnt) (exact->inexact sim-w)))
         (lowbit?    (fx< (quant-dtype->bits qdt) 16))
         (sched      (compose-npu-schedule
                       double-buffer: db0
                       topology: (cond ((and lowbit? disagg0?) 'tri-core)
                                       (disagg0? 'dual-core)
                                       (else 'fused))
                       quant-dtype: qdt
                       epilogue-vec: epilogue-vec))
         (ast        (.call sched .emit-kernel-ast
                       AscendPipeTileLowering.
                       (if lowbit? 'kont_npu_pareto_qring 'kont_npu_pareto_cand)
                       kt0 tm0 tn0 tk0
                       wave-tiles: sim-w))
         (cst        (tile-kernel-ast->c-tree "ascend" ast))
         (ulp-ok?    (c-tree-audit-0ulp-clean? cst))
         (pipe-ok?   (c-tree-audit-npu-pipe-deadlock-free? cst forbid-pipe-all?: #t))
         (pool-rep   (c-tree-audit-sram-pools cst
                       pool-budgets: (.@ physics sram-pools-bytes)
                       double-buffer: db0))
         (life-plan  (%candidate-sram-lifetime-plan tm0 tn0 tk0 db0 qdt physics))
         (sram-ok?   (and (npu-sram-pool-report-admitted? pool-rep)
                          (.@ life-plan admitted?)))
         (gantt      (simulate-c-tree-npu-5pipe-gantt cst
                       iterations: kt0 double-buffer: db0
                       tile-m: tm0 tile-n: tn0 tile-k: tk0
                       quant-dtype: qdt physics: physics))
         (bneck      (analyze-cst-npu-bottleneck gantt))
         (adm?       (and ulp-ok? pipe-ok? sram-ok? (.@ gantt admitted?)))
         (sim-us     (exact->inexact (.@ gantt total-us)))
         (l2-line    (if (.has? physics l2-write-line-bytes) (.@ physics l2-write-line-bytes) 512))
         (row-bytes  (fx* tn0 4))
         (l2-ok?     (fx= (fxmodulo row-bytes l2-line) 0))
         (rmw-f      (if (and mexact? (not l2-ok?) (.has? physics l2-sub512-rmw-factor))
                       (exact->inexact (.@ physics l2-sub512-rmw-factor))
                       1.0))
         (uflag-ok?  (not (.@ tsplit uflag-disable-required?)))
         (tile-us    (fl/ (fl* sim-us rmw-f) (exact->inexact sim-w)))
         (wave-us    (if adm?
                       (%round-3 (fl* wave-scale (fl* k-scale (fl* sim-us rmw-f))))
                       0.0))
         (why        (cond
                       (adm? 'admitted)
                       ((not sram-ok?) 'npu-sram-pool-overflow)
                       ((not pipe-ok?) 'npu-pipe-deadlock-hazard)
                       ((not ulp-ok?)  'ulp-safety-violation)
                       (else (.@ gantt reason)))))
    (.o admitted?: adm?
        reason: why
        tm: tm0 tn: tn0 tk: tk0
        quant-dtype: qdt
        k-tiles: kt0
        sim-waves: sim-w
        double-buffer: db0
        disaggregated?: disagg0?
        grid-tiles: grid-cnt
        tile-total-us: (%round-3 tile-us)
        wave-total-us: wave-us
        overlap-efficiency-pct: (.@ gantt overlap-efficiency-pct)
        exposed-wait-bubble-us: (.@ gantt exposed-wait-bubble-us)
        pipe-utilizations: (.@ gantt pipe-utilizations)
        sync-mode: (.@ gantt sync-mode)
        pipe-safe?: pipe-ok?
        zero-ulp-safe?: ulp-ok?
        sram-safe?: sram-ok?
        l2-512b-aligned?: l2-ok?
        uflag-safe?: uflag-ok?
        has-tail?: (.@ tsplit has-any-tail?)
        mac-efficiency-pct: (.@ tsplit mac-efficiency-pct)
        tail-split: tsplit
        sram-lifetime: life-plan
        sram-lifetime-peak-bytes: (.@ life-plan total-peak-bytes)
        sram-lifetime-saved-bytes: (.@ life-plan total-saved-bytes)
        sram-high-water-bytes: (npu-sram-pool-report-pool-usage-bytes pool-rep)
        sram-overflow-pools: (npu-sram-pool-report-overflow-pools pool-rep)
        bottleneck: bneck)))

;; Exact Scheme mirror of Lean 4 `selectParetoWinner` (Theorems 7a & 7b).
(def (%select-pareto-min cands)
  (let lp ((xs cands) (best #f))
    (if (null? xs)
      best
      (let ((c (car xs)))
        (if (not (.@ c admitted?))
          (lp (cdr xs) best)
          (if (or (not best)
                  (fl< (exact->inexact (.@ c wave-total-us))
                       (exact->inexact (.@ best wave-total-us))))
            (lp (cdr xs) c)
            (lp (cdr xs) best)))))))

(def (%rejected-pareto (why : :symbol) (prof-id : :symbol) (m : :fixnum) (n : :fixnum) (k : :fixnum))
  (.o admitted?: #f
      reason: why
      profile-id: prof-id
      quant-dtype: 'fp16
      m-dim: m n-dim: n k-dim: k
      candidate-count: 0
      admitted-count: 0
      winner: #f
      amdahl-crossover: (.o fused-admitted?: #f
                            disaggregated-admitted?: #f
                            best-fused-us: 0.0
                            best-disaggregated-us: 0.0
                            disaggregation-wins?: #f
                            amdahl-net-gain-us: 0.0)
      double-buffer-crossover: (.o db1-admitted?: #f
                                   db2-admitted?: #f
                                   best-db1-us: 0.0
                                   best-db2-us: 0.0
                                   db2-wins?: #f
                                   db2-speedup-us: 0.0)
      candidates: '()))

;; Run the Lean-4-certified multi-SKU Pareto tile auto-tuner over real compiled CSTs.
(def (auto-tune-npu-tile-schedule
       spec
       physics: (physics-arg #f))
  (if (not (%pareto-obj? spec))
    (%rejected-pareto 'invalid-pareto-spec 'ascend-910b 0 0 0)
    (let* ((prof-raw (%pareto-get spec "npu_profile" 'npu-profile #f))
           (phys-ov  (%pareto-get spec "physics_override" 'physics-override #f))
           (physics  (with-catch
                       (lambda (_e) #f)
                       (lambda ()
                         (cond
                           ((object? physics-arg)
                            (if phys-ov (resolve-npu-physics physics-arg phys-ov) physics-arg))
                           (prof-raw (resolve-npu-physics prof-raw phys-ov))
                           (phys-ov  (resolve-npu-physics Ascend910BPhysics. phys-ov))
                           (else     Ascend910BPhysics.))))))
      (if (not (object? physics))
        (%rejected-pareto 'unknown-npu-physics-profile 'unknown 0 0 0)
        (let* ((prof-id (if (.has? physics profile-id) (.@ physics profile-id) 'ascend-910b))
               (m0      (%pareto-get spec "m_dim" 'm-dim 128))
               (n0      (%pareto-get spec "n_dim" 'n-dim 128))
               (k0      (%pareto-get spec "k_dim" 'k-dim 256))
               (qdt     (%pareto-sym (%pareto-get spec "quant_dtype" 'quant-dtype 'fp16) 'fp16))
               (epi-raw (%pareto-get spec "epilogue_vec" 'epilogue-vec 'silu))
               (epi-vec (cond ((eq? epi-raw #f) #f)
                              ((eq? epi-raw 'none) #f)
                              ((and (string? epi-raw) (string=? epi-raw "none")) #f)
                              (else (%pareto-sym epi-raw 'silu))))
               (tiles   (%pareto-get spec "candidate_tiles" 'candidate-tiles +default-npu-pareto-tile-lattice+))
               (dbs     (%pareto-get spec "double_buffers" 'double-buffers '(1 2)))
               (dmodes  (%pareto-get spec "disaggregation_modes" 'disaggregation-modes '(#f #t)))
               (mexact? (eq? (%pareto-get spec "microarch_exact" 'microarch-exact? #f) #t)))
          (if (not (and (fixnum? m0) (fx>= m0 1)
                        (fixnum? n0) (fx>= n0 1)
                        (fixnum? k0) (fx>= k0 1)
                        (list? tiles) (pair? tiles)
                        (list? dbs) (pair? dbs)
                        (list? dmodes) (pair? dmodes)))
            (%rejected-pareto 'malformed-pareto-parameters prof-id 0 0 0)
            (let* ((cands
                     (let lp-t ((ts tiles) (acc '()))
                       (if (null? ts)
                         (reverse acc)
                         (let* ((t (car ts))
                                (tm (car t)) (tn (cadr t)) (tk (caddr t)))
                           (let lp-db ((ds dbs) (acc2 acc))
                             (if (null? ds)
                               (lp-t (cdr ts) acc2)
                               (let ((db (car ds)))
                                 (let lp-dm ((ms dmodes) (acc3 acc2))
                                   (if (null? ms)
                                     (lp-db (cdr ds) acc3)
                                     (let ((c (%evaluate-candidate
                                                tm tn tk db (car ms)
                                                m0 n0 k0 qdt epi-vec physics
                                                microarch-exact?: mexact?)))
                                       (lp-dm (cdr ms) (cons c acc3))))))))))))
                   (admitted (filter (lambda (c) (.@ c admitted?)) cands))
                   (win-obj  (%select-pareto-min cands))
                   (best-f   (%select-pareto-min (filter (lambda (c) (not (.@ c disaggregated?))) cands)))
                   (best-d   (%select-pareto-min (filter (lambda (c) (.@ c disaggregated?)) cands)))
                   (best-db1 (%select-pareto-min (filter (lambda (c) (fx= (.@ c double-buffer) 1)) cands)))
                   (best-db2 (%select-pareto-min (filter (lambda (c) (fx= (.@ c double-buffer) 2)) cands)))
                   (f-us     (if best-f (exact->inexact (.@ best-f wave-total-us)) 0.0))
                   (d-us     (if best-d (exact->inexact (.@ best-d wave-total-us)) 0.0))
                   (db1-us   (if best-db1 (exact->inexact (.@ best-db1 wave-total-us)) 0.0))
                   (db2-us   (if best-db2 (exact->inexact (.@ best-db2 wave-total-us)) 0.0))
                   (d-wins?  (and best-d (or (not best-f) (fl< d-us f-us))))
                   (db2-win? (and best-db2 (or (not best-db1) (fl< db2-us db1-us))))
                   (gain-us  (if (and best-f best-d) (%round-3 (fl- f-us d-us)) 0.0))
                   (db-gain  (if (and best-db1 best-db2) (%round-3 (fl- db1-us db2-us)) 0.0))
                   (amdahl   (.o fused-admitted?: (and best-f #t)
                                 disaggregated-admitted?: (and best-d #t)
                                 best-fused-us: (%round-3 f-us)
                                 best-disaggregated-us: (%round-3 d-us)
                                 disaggregation-wins?: (and d-wins? #t)
                                 amdahl-net-gain-us: gain-us))
                   (db-xover (.o db1-admitted?: (and best-db1 #t)
                                 db2-admitted?: (and best-db2 #t)
                                 best-db1-us: (%round-3 db1-us)
                                 best-db2-us: (%round-3 db2-us)
                                 db2-wins?: (and db2-win? #t)
                                 db2-speedup-us: db-gain)))
              (.o admitted?: (and win-obj #t)
                  reason: (if win-obj 'admitted 'no-admissible-tile-in-lattice)
                  profile-id: prof-id
                  quant-dtype: qdt
                  m-dim: m0 n-dim: n0 k-dim: k0
                  candidate-count: (length cands)
                  admitted-count: (length admitted)
                  winner: win-obj
                  amdahl-crossover: amdahl
                  double-buffer-crossover: db-xover
                  candidates: cands))))))))

(def (%cand->hash c)
  (let ((hw-ht (make-hash-table)))
    (for-each (lambda (p) (hash-put! hw-ht (symbol->string (car p)) (cdr p)))
              (.@ c sram-high-water-bytes))
    (hash ("admitted"               (.@ c admitted?))
          ("reason"                 (symbol->string (.@ c reason)))
          ("tm"                     (.@ c tm))
          ("tn"                     (.@ c tn))
          ("tk"                     (.@ c tk))
          ("quant_dtype"            (symbol->string (.@ c quant-dtype)))
          ("k_tiles"                (.@ c k-tiles))
          ("sim_waves"              (.@ c sim-waves))
          ("double_buffer"          (.@ c double-buffer))
          ("disaggregated"          (.@ c disaggregated?))
          ("grid_tiles"             (.@ c grid-tiles))
          ("tile_total_us"          (.@ c tile-total-us))
          ("wave_total_us"          (.@ c wave-total-us))
          ("overlap_efficiency_pct" (.@ c overlap-efficiency-pct))
          ("exposed_wait_bubble_us" (.@ c exposed-wait-bubble-us))
          ("sync_mode"              (symbol->string (.@ c sync-mode)))
          ("pipe_safe"                 (.@ c pipe-safe?))
          ("zero_ulp_safe"             (.@ c zero-ulp-safe?))
          ("sram_safe"                 (.@ c sram-safe?))
          ("has_tail"                  (.@ c has-tail?))
          ("mac_efficiency_pct"        (.@ c mac-efficiency-pct))
          ("sram_lifetime_peak_bytes"  (.@ c sram-lifetime-peak-bytes))
          ("sram_lifetime_saved_bytes" (.@ c sram-lifetime-saved-bytes))
          ("sram_high_water_bytes"     hw-ht)
          ("bottleneck"             (npu-bottleneck-report->hash (.@ c bottleneck))))))

(def (npu-pareto-receipt->hash rcpt)
  (let ((ax (.@ rcpt amdahl-crossover))
        (dx (.@ rcpt double-buffer-crossover)))
    (hash ("admitted"         (.@ rcpt admitted?))
          ("reason"           (symbol->string (.@ rcpt reason)))
          ("profile_id"       (symbol->string (.@ rcpt profile-id)))
          ("quant_dtype"      (symbol->string (.@ rcpt quant-dtype)))
          ("m_dim"            (.@ rcpt m-dim))
          ("n_dim"            (.@ rcpt n-dim))
          ("k_dim"            (.@ rcpt k-dim))
          ("candidate_count"  (.@ rcpt candidate-count))
          ("admitted_count"   (.@ rcpt admitted-count))
          ("winner"           (and (.@ rcpt winner) (%cand->hash (.@ rcpt winner))))
          ("amdahl_crossover"
           (hash ("fused_admitted"         (.@ ax fused-admitted?))
                 ("disaggregated_admitted" (.@ ax disaggregated-admitted?))
                 ("best_fused_us"          (.@ ax best-fused-us))
                 ("best_disaggregated_us"  (.@ ax best-disaggregated-us))
                 ("disaggregation_wins"    (.@ ax disaggregation-wins?))
                 ("amdahl_net_gain_us"     (.@ ax amdahl-net-gain-us))))
          ("double_buffer_crossover"
           (hash ("db1_admitted"   (.@ dx db1-admitted?))
                 ("db2_admitted"   (.@ dx db2-admitted?))
                 ("best_db1_us"    (.@ dx best-db1-us))
                 ("best_db2_us"    (.@ dx best-db2-us))
                 ("db2_wins"       (.@ dx db2-wins?))
                 ("db2_speedup_us" (.@ dx db2-speedup-us))))
          ("candidates"       (map %cand->hash (.@ rcpt candidates))))))
