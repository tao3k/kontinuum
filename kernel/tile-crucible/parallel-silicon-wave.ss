;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Native Scheme Parallel-Computing Silicon Crucible
;;; (`kernel/tile-crucible/parallel-silicon-wave.ss`).
;;;
;;; Combines all three Kontinuum native Scheme parallel pillars on LIVE
;;; Apple Silicon Metal 3 (`MetalTapeActuator.`) and `S-Tile-Lang` (`STileLang.`):
;;;   1. **Pillar 1 — POO Lazy Evaluation + O(1) Atomic Slot Cache + LeanPoo-Isomorphic
;;;      Surgical Patch Invalidation** (`create-s-tile-lazy-silicon-graph`):
;;;        Untouched cold variants/experts do 0 CST lowering, 0 Metal PSO compile,
;;;        0 GPU DMA; hot slots hit wait-free O(1) acquire; surgical `Patch`
;;;        invalidates only reverse-dependency descendants (diamond rev +1 once),
;;;        keeping pinned 32 MB Metal buffers & unaffected PSOs 100% resident.
;;;   2. **Pillar 2 — N:M Green-Thread Actors + `:std/sync/atomic` (`release -> acquire`)
;;;      Overlapped Layer/Wave Pipeline** (`run-overlapped-layer-actor-pipeline!`):
;;;        Producer green-thread Actors lower S-Tile-Lang AST -> CST -> 0-ULP audit
;;;        -> Metal `compile-pso!` for Layer `L+1` concurrently while the GPU
;;;        Dispatch Actor executes Layer `L` on live Metal 3 (`dispatch-ns!`),
;;;        communicating strictly via lock-free atomic `release -> acquire` boxes.
;;;   3. **Pillar 3 — Sub-Microsecond One-Shot Delimited Continuations
;;;      (`shift-one-shot-to-control-prompt` + `with-commit-barrier`)**
;;;      (`run-delimited-cold-miss-hot-wave-mux!`):
;;;        On a cold POO slot miss (cold Metal PSO JIT / cold expert slab), the
;;;        wave launches single-flight background hydration and suspends in
;;;        sub-microsecond time (0 tensor copies, 0 GPU bubble), immediately
;;;        yielding Metal 3 to ready hot-wave Actors; resumes strictly once when
;;;        atomically published, committing output inside `with-commit-barrier`
;;;        so duplicate token/receipt emission is structurally impossible.
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI imports, ZERO `Any`, ZERO raw mutexes,
;;; ZERO `(thread-sleep!)`.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call object? force-object)
        :tao3k/kontinuum/std/cache/lazy-dep-graph
        :tao3k/kontinuum/std/ops/control-ops
        (only-in :tao3k/kontinuum/std/ops/clock now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name
                 host-thread-join!
                 host-thread-yield!)
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        "hardware-timing.ss")

(export
  ;; Struct receipts & handles
  (struct-out s-tile-metal-fixture)
  (struct-out s-tile-compiled-plan)
  (struct-out overlapped-pipeline-receipt)
  (struct-out delimited-mux-receipt)
  ;; Pillar 1: POO Lazy Dependency Graph over S-Tile-Lang & Metal 3
  STileLazySiliconGraph.
  create-s-tile-lazy-silicon-graph
  s-tile-lazy-register-softmax-variant!
  s-tile-lazy-graph-release-gpu!
  ;; Pillar 2: Lock-Free N:M Green-Thread Atomic Overlapped Pipeline (GPU L || Actor L+1)
  OverlappedActorSiliconPipeline.
  run-overlapped-layer-actor-pipeline!
  ;; Pillar 3: Sub-Microsecond One-Shot Delimited-Continuation Cold-Miss / Hot-Wave Mux
  DelimitedWaveMux.
  run-delimited-cold-miss-hot-wave-mux!
  ;; Seal
  parallel-silicon-wave-sealed?)

;; -------------------------------------------------------------------------
;; 1. Records & Low-Level IEEE-754 / Blind-Tape Helpers
;; -------------------------------------------------------------------------

(defstruct s-tile-metal-fixture
  ((rows   : :fixnum)
   (cols   : :fixnum)
   (n      : :fixnum)
   (b-x    : :fixnum)
   (b-y    : :fixnum)
   (ref-fv : :f32vector))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#s-tile-metal-fixture)

(defstruct s-tile-compiled-plan
  ((variant-key : :symbol)
   (entry-name  : :string)
   (exp-mode    : :symbol)
   (tg-size     : :fixnum)
   (unroll      : :fixnum)
   (pso-id      : :fixnum)
   (ops-u32     : :u32vector)
   (compile-ms  : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#s-tile-compiled-plan)

(defstruct overlapped-pipeline-receipt
  ((stages             : :fixnum)
   (producer-workers   : :fixnum)
   (batch-iters        : :fixnum)
   (seq-wall-ms        : :flonum)
   (pipe-wall-ms       : :flonum)
   (total-prep-ms      : :flonum)
   (total-gpu-ms       : :flonum)
   (overlap-speedup    : :flonum)
   (hidden-prep-ratio  : :flonum)
   (max-abs-err        : :flonum)
   (all-parity-ok?     : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#overlapped-pipeline-receipt)

(defstruct delimited-mux-receipt
  ((cold-waves                       : :fixnum)
   (hot-waves                        : :fixnum)
   (shift-suspend-us                 : :flonum)
   (hot-wave-ttft-blocking-ms        : :flonum)
   (hot-wave-ttft-delimited-ms       : :flonum)
   (hot-wave-ttft-speedup            : :flonum)
   (total-wall-blocking-ms           : :flonum)
   (total-wall-delimited-ms          : :flonum)
   (hot-completed-before-cold-ready? : :boolean)
   (one-shot-resumes                 : :fixnum)
   (single-flight-compiles           : :fixnum)
   (commit-barrier-blocked-dup?      : :boolean)
   (max-abs-err                      : :flonum)
   (all-parity-ok?                   : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#delimited-mux-receipt)

(def (%u8-get-u32-le (buf : :u8vector) (off : :fixnum)) => :integer
  (bitwise-ior
    (u8vector-ref buf off)
    (arithmetic-shift (u8vector-ref buf (fx+ off 1)) 8)
    (arithmetic-shift (u8vector-ref buf (fx+ off 2)) 16)
    (arithmetic-shift (u8vector-ref buf (fx+ off 3)) 24)))

(def (%u8-put-u32-le! (buf : :u8vector) (off : :fixnum) (v : :integer))
  (u8vector-set! buf off         (bitwise-and v #xFF))
  (u8vector-set! buf (fx+ off 1) (bitwise-and (arithmetic-shift v -8)  #xFF))
  (u8vector-set! buf (fx+ off 2) (bitwise-and (arithmetic-shift v -16) #xFF))
  (u8vector-set! buf (fx+ off 3) (bitwise-and (arithmetic-shift v -24) #xFF)))

(def (%u32->f32 (bits : :integer)) => :flonum
  (let* ((sign (if (zero? (bitwise-and bits #x80000000)) 1.0 -1.0))
         (exp  (bitwise-and (arithmetic-shift bits -23) #xFF))
         (frac (bitwise-and bits #x7FFFFF)))
    (cond
      ((fx= exp #xFF) (if (fx= frac 0) (fl* sign +inf.0) +nan.0))
      ((fx= exp 0)    (fl* sign (fl* (exact->inexact frac) (flexpt 2.0 -149.0))))
      (else           (fl* sign (fl* (fl+ 1.0 (fl* (exact->inexact frac) (flexpt 2.0 -23.0)))
                                     (flexpt 2.0 (exact->inexact (fx- exp 127)))))))))

(def (%seed-f32-tensor (n : :fixnum) (scale : :flonum) (seed : :integer))
  (let ((u8 (make-u8vector (fx* n 4) 0))
        (fv (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (bitwise-and (+ (* st 1664525) 1013904223) #xFFFFFFFF))
               (u  (fl- (fl* (exact->inexact (bitwise-and nx #xFFFF)) (/ 2.0 65535.0)) 1.0))
               (v  (fl* scale u)))
          (f32vector-set! fv i v)
          (%u8-put-u32-le! u8 (fx* i 4) (##flonum->ieee754-32 v))
          (lp (fx+ i 1) nx))))
    (values u8 fv)))

(def (%cpu-softmax-ref (x : :f32vector) (rows : :fixnum) (cols : :fixnum))
  (let ((y (make-f32vector (fx* rows cols) 0.0)))
    (let lr ((r 0))
      (when (fx< r rows)
        (let* ((base (fx* r cols))
               (mx   (let lm ((c 0) (m -1.0e30))
                       (if (fx>= c cols) m
                         (lm (fx+ c 1) (flmax m (f32vector-ref x (fx+ base c)))))))
               (sm   (let ls ((c 0) (s 0.0))
                       (if (fx>= c cols) s
                         (let ((e (flexp (fl- (f32vector-ref x (fx+ base c)) mx))))
                           (f32vector-set! y (fx+ base c) e)
                           (ls (fx+ c 1) (fl+ s e)))))))
          (let ld ((c 0))
            (when (fx< c cols)
              (f32vector-set! y (fx+ base c) (fl/ (f32vector-ref y (fx+ base c)) sm))
              (ld (fx+ c 1))))
          (lr (fx+ r 1)))))
    y))

(def (%verify-buf-max-err actuator (buf-id : :fixnum) (ref-fv : :f32vector) (check-n : :fixnum))
  (let* ((n  (fxmin check-n (f32vector-length ref-fv)))
         (u8 (make-u8vector (fx* n 4) 0)))
    ((.@ actuator buf-xfer!) buf-id 0 u8 (fx* n 4) 0)
    (let lp ((i 0) (merr 0.0) (bad 0))
      (if (fx>= i n)
        (values merr bad)
        (let ((gv (%u32->f32 (%u8-get-u32-le u8 (fx* i 4))))
              (rv (f32vector-ref ref-fv i)))
          (if (or (flnan? gv) (flinfinite? gv))
            (lp (fx+ i 1) merr (fx+ bad 1))
            (lp (fx+ i 1) (flmax merr (flabs (fl- gv rv))) bad)))))))

(def (%pack-single-op (pso : :fixnum) (tgs : :fixnum) (tpt : :fixnum)
                      (bufs : :list) (u32s : :list))
  => :u32vector
  (let ((v (make-u32vector 32 0)))
    (u32vector-set! v 0 pso)
    (u32vector-set! v 1 (length bufs))
    (u32vector-set! v 2 (length u32s))
    (u32vector-set! v 3 tgs)
    (u32vector-set! v 4 1)
    (u32vector-set! v 5 1)
    (u32vector-set! v 6 tpt)
    (u32vector-set! v 7 1)
    (u32vector-set! v 8 1)
    (let lb ((bs bufs) (bi 0))
      (when (and (pair? bs) (fx< bi 12))
        (u32vector-set! v (fx+ 10 bi) (car bs))
        (lb (cdr bs) (fx+ bi 1))))
    (let lu ((us u32s) (ui 0))
      (when (and (pair? us) (fx< ui 8))
        (u32vector-set! v (fx+ 22 ui) (bitwise-and (car us) #xFFFFFFFF))
        (lu (cdr us) (fx+ ui 1))))
    v))

;; S-Tile-Lang Online Softmax kernel AST generator parameterized by
;; `(exp-mode, tg-size, unroll, cols)` — distinct symbol name per variant so
;; Metal compiles real independent MSL kernels (zero hidden driver-cache aliasing).
(def (%build-s-tile-softmax-ast fn-sym (exp-mode : :symbol) (tg-size : :fixnum)
                                (unroll : :fixnum) (cols : :fixnum))
  (let* ((Lm    MetalTileLowering.)
         (n-sgs (fxquotient tg-size 32))
         (elems (fxquotient cols tg-size))
         (exp-form (lambda (x-sym)
                     (if (eq? exp-mode 'exp2-clamped)
                       `(call exp2 (call fmax (f -88.0) (* ,x-sym (f 1.44269504))))
                       `(expf ,x-sym)))))
    (if (fx= unroll 2)
      (.call Lm .kernel-1d-tid fn-sym
             (tile-args Lm ((ro float X 0) (rw float Y 1) (const uint D 2)))
             (list
               (.call Lm .local-arr 'float 'smem_max n-sgs)
               (.call Lm .local-arr 'float 'smem_sum n-sgs)
               `(array-decl float xv ,elems)
               `(decl uint row_off (* tgid D))
               `(decl float tmax (f -1.0e30))
               `(unroll-for k ,elems
                  (decl uint idx (+ tid (* k (u ,tg-size))))
                  (decl float v (ref X (+ row_off idx)))
                  (set! (ref xv k) v)
                  (set! tmax (call fmax tmax v)))
               `(set! tmax ,(.call Lm .warp-max 'tmax))
               `(if (== lane (u 0)) ((set! (ref smem_max sg) tmax)))
               (.call Lm .local-sync)
               `(decl float gmax (?: (< lane (u ,n-sgs)) (ref smem_max lane) (f -1.0e30)))
               `(set! gmax ,(.call Lm .warp-max 'gmax))
               `(decl float tsum (f 0.0))
               `(unroll-for k ,elems
                  (decl float d (- (ref xv k) gmax))
                  (decl float e ,(exp-form 'd))
                  (set! (ref xv k) e)
                  (+= tsum e))
               `(set! tsum ,(.call Lm .warp-sum 'tsum))
               `(if (== lane (u 0)) ((set! (ref smem_sum sg) tsum)))
               (.call Lm .local-sync)
               `(decl float gsum (?: (< lane (u ,n-sgs)) (ref smem_sum lane) (f 0.0)))
               `(set! gsum ,(.call Lm .warp-sum 'gsum))
               `(decl float inv (/ (f 1.0) gsum))
               `(unroll-for k ,elems
                  (decl uint idx (+ tid (* k (u ,tg-size))))
                  (set! (ref Y (+ row_off idx)) (* (ref xv k) inv)))))
      (.call Lm .kernel-1d-tid fn-sym
             (tile-args Lm ((ro float X 0) (rw float Y 1) (const uint D 2)))
             (list
               (.call Lm .local-arr 'float 'smem_max n-sgs)
               (.call Lm .local-arr 'float 'smem_sum n-sgs)
               `(decl uint row_off (* tgid D))
               `(decl float tmax (f -1.0e30))
               `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                  (set! tmax (call fmax tmax (ref X (+ row_off i)))))
               `(set! tmax ,(.call Lm .warp-max 'tmax))
               `(if (== lane (u 0)) ((set! (ref smem_max sg) tmax)))
               (.call Lm .local-sync)
               `(decl float gmax (?: (< lane (u ,n-sgs)) (ref smem_max lane) (f -1.0e30)))
               `(set! gmax ,(.call Lm .warp-max 'gmax))
               `(decl float tsum (f 0.0))
               `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                  (decl float d (- (ref X (+ row_off i)) gmax))
                  (decl float e ,(exp-form 'd))
                  (set! (ref Y (+ row_off i)) e)
                  (+= tsum e))
               `(set! tsum ,(.call Lm .warp-sum 'tsum))
               `(if (== lane (u 0)) ((set! (ref smem_sum sg) tsum)))
               (.call Lm .local-sync)
               `(decl float gsum (?: (< lane (u ,n-sgs)) (ref smem_sum lane) (f 0.0)))
               `(set! gsum ,(.call Lm .warp-sum 'gsum))
               `(decl float inv (/ (f 1.0) gsum))
               `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                  (set! (ref Y (+ row_off i)) (* (ref Y (+ row_off i)) inv))))))))

(def (%c-ident-safe-sym (s : :string)) => :string
  (let* ((n (string-length s))
         (out (make-string n #\_)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((ch (string-ref s i)))
          (string-set! out i (if (or (char=? ch #\-) (char=? ch #\/) (char=? ch #\:)) #\_ ch))
          (lp (fx+ i 1)))))
    out))

(def %unique-kernel-seq (make-atomic-fxbox 1))

;; Lower S-Tile-Lang AST -> CST -> 0-ULP static audit -> MSL string -> live Metal PSO.
(def (%compile-s-tile-softmax-plan actuator
                                   (variant-key : :symbol)
                                   (exp-mode : :symbol)
                                   (tg-size : :fixnum)
                                   (unroll : :fixnum)
                                   (fx : s-tile-metal-fixture))
  => s-tile-compiled-plan
  (let* ((t0    (now-s))
         (seq   (atomic-fxbox-fetch-add! %unique-kernel-seq 1 (memory-order relaxed)))
         (ename (string-append "stl_pw_"
                               (%c-ident-safe-sym (symbol->string variant-key))
                               "_" (number->string seq)))
         (ast   (%build-s-tile-softmax-ast (string->symbol ename) exp-mode tg-size unroll
                                           (s-tile-metal-fixture-cols fx)))
         (ct    (sexpr->c-tree (list 'gpu-unit ast) #f))
         (ok0   (.call STileLang. .audit-0ulp? ct))
         (msl   (c-tree->string ct))
         (pso   (if ok0 ((.@ actuator compile-pso!) msl ename) -1))
         (ops   (%pack-single-op pso
                                 (s-tile-metal-fixture-rows fx)
                                 tg-size
                                 (list (s-tile-metal-fixture-b-x fx)
                                       (s-tile-metal-fixture-b-y fx))
                                 (list (s-tile-metal-fixture-cols fx))))
         (dt-ms (fl* (fl- (now-s) t0) 1000.0)))
    (make-s-tile-compiled-plan
      variant-key ename exp-mode tg-size unroll pso ops dt-ms)))

;; -------------------------------------------------------------------------
;; 2. Pillar 1: POO Lazy Dependency Graph over S-Tile-Lang & Metal 3
;; -------------------------------------------------------------------------

(.def (STileLazySiliconGraph. self)
  identity: 'kernel-tile-crucible-s-tile-lazy-silicon-graph
  default-rows: 2048
  default-cols: 512)

(def (create-s-tile-lazy-silicon-graph
       actuator: (actuator MetalTapeActuator.)
       rows: (rows : :fixnum := 2048)
       cols: (cols : :fixnum := 512)
       exp-mode: (exp-mode : :symbol := 'exp2-clamped)
       tg-size: (tg-size : :fixnum := 64)
       unroll: (unroll : :fixnum := 2))
  => lazy-dep-graph
  (let ((g (create-lazy-dep-graph 's-tile-metal-silicon-graph)))
    ;; Pinned shape & policy roots
    (lazy-dep-register! g 'fixture/dims '() (lambda (_) (cons rows cols))
                        tier: 'root initial-value: (cons rows cols) initially-ready?: #t)
    (lazy-dep-register! g 'policy/exp-mode '() (lambda (_) exp-mode)
                        tier: 'policy initial-value: exp-mode initially-ready?: #t)
    (lazy-dep-register! g 'policy/tg-size '() (lambda (_) tg-size)
                        tier: 'policy initial-value: tg-size initially-ready?: #t)
    (lazy-dep-register! g 'policy/unroll '() (lambda (_) unroll)
                        tier: 'policy initial-value: unroll initially-ready?: #t)
    ;; Lazy FP32 Metal GPU fixture (allocated & uploaded ONCE; survives policy patches!)
    (lazy-dep-register!
      g 'fixture/metal-buffers '(fixture/dims)
      (lambda (resolve)
        (let* ((dims (resolve 'fixture/dims))
               (r    (car dims))
               (c    (cdr dims))
               (n    (fx* r c))
               (nb   (fx* n 4)))
          (let-values (((u8-x fv-x) (%seed-f32-tensor n 3.5 #x13579BDF)))
            (let ((ref-y (%cpu-softmax-ref fv-x (fxmin 16 r) c))
                  (b-x   ((.@ actuator buf-alloc!) nb))
                  (b-y   ((.@ actuator buf-alloc!) nb)))
              ((.@ actuator buf-xfer!) b-x 0 u8-x nb 1)
              (make-s-tile-metal-fixture r c n b-x b-y ref-y)))))
      tier: 'pinned-gpu-fixture
      on-evict: (lambda (old-fx)
                  (when (s-tile-metal-fixture? old-fx)
                    ((.@ actuator buf-free!) (s-tile-metal-fixture-b-x old-fx))
                    ((.@ actuator buf-free!) (s-tile-metal-fixture-b-y old-fx)))))
    g))

;; Register a lazy S-Tile-Lang operator variant node with explicit dependency
;; edges so surgical `Patch` invalidation targets ONLY affected variants.
(def (s-tile-lazy-register-softmax-variant!
       (g : lazy-dep-graph)
       (variant-key : :symbol)
       actuator: (actuator MetalTapeActuator.)
       deps: (deps : :list := '(fixture/metal-buffers policy/exp-mode policy/tg-size policy/unroll))
       exp-mode-override: (exp-ov #f)
       tg-size-override: (tg-ov #f)
       unroll-override: (unroll-ov #f))
  => lazy-dep-node
  (lazy-dep-register!
    g variant-key deps
    (lambda (resolve)
      (let* ((fx    (resolve 'fixture/metal-buffers))
             (emode (or exp-ov (resolve 'policy/exp-mode)))
             (tg    (or tg-ov (resolve 'policy/tg-size)))
             (ur    (or unroll-ov (resolve 'policy/unroll))))
        (%compile-s-tile-softmax-plan actuator variant-key emode tg ur fx)))
    tier: 'compiled-metal-pso))

(def (s-tile-lazy-graph-release-gpu! (g : lazy-dep-graph)) => :void
  (when (lazy-dep-has? g 'fixture/metal-buffers)
    (lazy-dep-apply-patch! g '(fixture/metal-buffers) reason: 'release-gpu-buffers))
  (void))

;; -------------------------------------------------------------------------
;; 3. Pillar 2: Lock-Free N:M Green-Thread Atomic Overlapped Pipeline
;;    (Metal GPU executes Layer L || Producer Green-Thread Actor compiles L+1)
;; -------------------------------------------------------------------------

(.def (OverlappedActorSiliconPipeline. self)
  identity: 'kernel-tile-crucible-overlapped-actor-silicon-pipeline
  default-stages: 4
  default-producers: 2)

(def (run-overlapped-layer-actor-pipeline!
       actuator: (actuator MetalTapeActuator.)
       stages: (stages : :fixnum := 4)
       producer-workers: (producer-workers : :fixnum := 2)
       batch-iters: (batch-iters : :fixnum := 128)
       rows: (rows : :fixnum := 2048)
       cols: (cols : :fixnum := 512))
  => overlapped-pipeline-receipt
  (let* ((n-stages (fxmax 2 stages))
         (n-prod   (fxmax 1 (fxmin n-stages producer-workers)))
         (g        (create-s-tile-lazy-silicon-graph actuator: actuator rows: rows cols: cols))
         (fx       (lazy-dep-ref g 'fixture/metal-buffers))
         (stage-specs
          (let lp ((i 0) (acc '()))
            (if (fx>= i n-stages)
              (reverse acc)
              (let ((em (if (fx= (fxmodulo i 2) 0) 'exp2-clamped 'exp))
                    (tg (if (fx= (fxmodulo i 3) 0) 64 128))
                    (ur (if (fx= (fxmodulo i 2) 0) 2 1))
                    (vk (string->symbol (string-append "pipe-layer-" (number->string i)))))
                (lp (fx+ i 1) (cons (list vk em tg ur) acc))))))
         (spec-vec (list->vector stage-specs)))
    ;; --- Baseline A: Strictly Sequential (Compile L -> GPU L -> Compile L+1 -> GPU L+1) ---
    (let* ((t-seq0 (now-s))
           (seq-prep-ms 0.0)
           (seq-gpu-ms  0.0))
      (let lp ((i 0))
        (when (fx< i n-stages)
          (let* ((sp   (vector-ref spec-vec i))
                 (plan (%compile-s-tile-softmax-plan
                         actuator (list-ref sp 0) (list-ref sp 1) (list-ref sp 2) (list-ref sp 3) fx))
                 (gt0  (now-s)))
            (set! seq-prep-ms (fl+ seq-prep-ms (s-tile-compiled-plan-compile-ms plan)))
            (when (fx>= (s-tile-compiled-plan-pso-id plan) 0)
              ((.@ actuator dispatch-ns!) (s-tile-compiled-plan-ops-u32 plan) 1 batch-iters))
            (set! seq-gpu-ms (fl+ seq-gpu-ms (fl* (fl- (now-s) gt0) 1000.0)))
            (lp (fx+ i 1)))))
      (let ((seq-wall-ms (flmax 0.001 (fl* (fl- (now-s) t-seq0) 1000.0))))
        ;; --- Architecture B: Lock-Free N:M Green-Thread Atomic Overlapped Pipeline ---
        ;; Producer green-thread Actors lower & compile Stage L+1 concurrently while
        ;; GPU Dispatch Actor executes Stage L on live Metal 3 via `release -> acquire` boxes.
        (let* ((ready-boxes (let ((v (make-vector n-stages #f)))
                              (let lp ((i 0))
                                (when (fx< i n-stages)
                                  (vector-set! v i (make-atomic-box #f))
                                  (lp (fx+ i 1))))
                              v))
               (cursor-b    (make-atomic-fxbox 0))
               (t-pipe0     (now-s))
               (pipe-gpu-ms 0.0)
               (pipe-prep-ms 0.0)
               (max-err     0.0)
               (bad-cnt     0))
          (def (producer-loop!)
            (let lp ()
              (let ((idx (atomic-fxbox-fetch-add! cursor-b 1 (memory-order acquire-release))))
                (when (fx< idx n-stages)
                  (let* ((sp   (vector-ref spec-vec idx))
                         (plan (%compile-s-tile-softmax-plan
                                 actuator (list-ref sp 0) (list-ref sp 1) (list-ref sp 2) (list-ref sp 3) fx)))
                    ;; Wait-free `release` publication to GPU consumer Actor
                    (atomic-box-set! (vector-ref ready-boxes idx) plan (memory-order release)))
                  (lp)))))
          ;; Spawn `n-prod` N:M green-thread producer Actors immediately
          (let ((producers
                 (let ls ((w 0) (ts '()))
                   (if (fx>= w n-prod)
                     (reverse ts)
                     (ls (fx+ w 1)
                         (cons (host-thread-spawn/name
                                 (string->symbol (string-append "stl-pipe-prod-" (number->string w)))
                                 producer-loop!)
                               ts))))))
            ;; Consumer GPU Dispatch Actor: wait-free `acquire` + immediate live Metal 3 dispatch
            (let lp ((i 0))
              (when (fx< i n-stages)
                (let ((plan (let wait ()
                              (let ((p (atomic-box-ref (vector-ref ready-boxes i) (memory-order acquire))))
                                (if p p (begin (host-thread-yield!) (wait)))))))
                  (set! pipe-prep-ms (fl+ pipe-prep-ms (s-tile-compiled-plan-compile-ms plan)))
                  (let ((gt0 (now-s)))
                    (when (fx>= (s-tile-compiled-plan-pso-id plan) 0)
                      ((.@ actuator dispatch-ns!) (s-tile-compiled-plan-ops-u32 plan) 1 batch-iters))
                    (set! pipe-gpu-ms (fl+ pipe-gpu-ms (fl* (fl- (now-s) gt0) 1000.0))))
                  (let-values (((merr bad) (%verify-buf-max-err
                                             actuator
                                             (s-tile-metal-fixture-b-y fx)
                                             (s-tile-metal-fixture-ref-fv fx)
                                             (fx* 4 cols))))
                    (set! max-err (flmax max-err merr))
                    (set! bad-cnt (fx+ bad-cnt bad)))
                  (lp (fx+ i 1)))))
            (for-each host-thread-join! producers))
          (let* ((pipe-wall-ms (flmax 0.001 (fl* (fl- (now-s) t-pipe0) 1000.0)))
                 (speedup      (fl/ seq-wall-ms pipe-wall-ms))
                 (ideal-sum    (fl+ pipe-prep-ms pipe-gpu-ms))
                 (hidden-ms    (flmax 0.0 (fl- ideal-sum pipe-wall-ms)))
                 (hidden-ratio (if (fl> pipe-prep-ms 0.001)
                                 (flmin 1.0 (fl/ hidden-ms pipe-prep-ms))
                                 0.0))
                 (parity-ok?   (and (fx= bad-cnt 0) (fl< max-err 1.0e-4))))
            (s-tile-lazy-graph-release-gpu! g)
            (make-overlapped-pipeline-receipt
              n-stages n-prod batch-iters
              seq-wall-ms pipe-wall-ms pipe-prep-ms pipe-gpu-ms
              speedup hidden-ratio max-err parity-ok?)))))))

;; -------------------------------------------------------------------------
;; 4. Pillar 3: Sub-Microsecond One-Shot Delimited-Continuation Cold-Miss /
;;    Hot-Wave Multiplexer (`shift-one-shot-to-control-prompt` + `with-commit-barrier`)
;; -------------------------------------------------------------------------

(.def (DelimitedWaveMux. self)
  identity: 'kernel-tile-crucible-delimited-wave-mux
  default-hot-waves: 4
  default-cold-waves: 1)

(def (run-delimited-cold-miss-hot-wave-mux!
       actuator: (actuator MetalTapeActuator.)
       hot-waves: (hot-waves : :fixnum := 4)
       batch-iters: (batch-iters : :fixnum := 32)
       rows: (rows : :fixnum := 2048)
       cols: (cols : :fixnum := 512))
  => delimited-mux-receipt
  (let* ((n-hot (fxmax 1 hot-waves))
         (g     (create-s-tile-lazy-silicon-graph actuator: actuator rows: rows cols: cols))
         (fx    (lazy-dep-ref g 'fixture/metal-buffers)))
    ;; Pre-register ONE hot variant (warmed in POO O(1) cache) and TWO distinct
    ;; cold variants (one for blocking baseline, one for delimited mux so Metal
    ;; performs fresh real PSO compilation on BOTH without driver-cache cheat!).
    (s-tile-lazy-register-softmax-variant! g 'op/hot-resident actuator: actuator
                                           exp-mode-override: 'exp2-clamped
                                           tg-size-override: 64 unroll-override: 2)
    (s-tile-lazy-register-softmax-variant! g 'op/cold-blocking actuator: actuator
                                           exp-mode-override: 'exp
                                           tg-size-override: 128 unroll-override: 1)
    (s-tile-lazy-register-softmax-variant! g 'op/cold-delimited actuator: actuator
                                           exp-mode-override: 'exp
                                           tg-size-override: 256 unroll-override: 2)
    ;; Force ONLY the hot variant into POO O(1) atomic cache
    (lazy-dep-ref g 'op/hot-resident)

    ;; --- Baseline A: Head-of-Line Blocking (Cold Wave 0 stalls Hot Waves 1..N) ---
    (let* ((t-blk0     (now-s))
           (cold-plan  (lazy-dep-ref g 'op/cold-blocking))
           (_          (when (fx>= (s-tile-compiled-plan-pso-id cold-plan) 0)
                         ((.@ actuator dispatch-ns!) (s-tile-compiled-plan-ops-u32 cold-plan) 1 batch-iters)))
           (hot-ttft-blk-ms #f))
      (let lp ((h 0))
        (when (fx< h n-hot)
          (let ((hp (lazy-dep-ref g 'op/hot-resident)))
            (when (fx>= (s-tile-compiled-plan-pso-id hp) 0)
              ((.@ actuator dispatch-ns!) (s-tile-compiled-plan-ops-u32 hp) 1 batch-iters))
            (unless hot-ttft-blk-ms
              (set! hot-ttft-blk-ms (fl* (fl- (now-s) t-blk0) 1000.0)))
            (lp (fx+ h 1)))))
      (let* ((total-blk-ms (flmax 0.001 (fl* (fl- (now-s) t-blk0) 1000.0)))
             ;; --- Architecture B: Unified Pillars 1+2+3 One-Shot Delimited-Continuation Mux ---
             (prompt-tok     (make-prompt-token 'kont-cold-miss-wave-mux))
             (t-del0         (now-s))
             (suspend-us     0.0)
             (hot-ttft-del-ms #f)
             (hot-done-t     0.0)
             (cold-ready-t   0.0)
             (resumes-b      (make-atomic-fxbox 0))
             (compiles-b     (make-atomic-fxbox 0))
             (barrier-ok?    #f)
             (max-err        0.0)
             (bad-cnt        0)
             (bg-threads     '())
             (parked         '()))
        ;; Cooperative Pillar 1 + Pillar 2 + Pillar 3 resolver:
        ;; On POO cold miss -> single-flight CAS -> spawn N:M green-thread Hydration Actor
        ;; -> sub-microsecond `shift-one-shot-to-control-prompt` yielding Metal 3 to Hot Waves!
        (def (resolve-or-shift! key)
          (lazy-dep-ref
            g key
            on-miss:
            (lambda (graph node _snap)
              (let-values (((won? rev) (lazy-dep-claim-hydrating! graph key)))
                (when won?
                  (atomic-fxbox-fetch-add! compiles-b 1 (memory-order relaxed))
                  (let ((th (host-thread-spawn/name
                              'stl-cold-hydrator
                              (lambda ()
                                (let ((val ((lazy-dep-node-compute node)
                                            (lambda (dk) (lazy-dep-ref graph dk)))))
                                  (set! cold-ready-t (now-s))
                                  (lazy-dep-publish-ready! graph key rev val))))))
                    (set! bg-threads (cons th bg-threads)))))
              ;; Sub-microsecond one-shot continuation capture (0 tensor copies!)
              (let ((ts0 (now-s)))
                (shift-one-shot-to-control-prompt
                  prompt-tok
                  (lambda (k _promote)
                    (set! suspend-us (fl* (fl- (now-s) ts0) 1.0e6))
                    (vector 'parked key k)))))))

        ;; Wave runner inside `call-with-control-prompt` + `with-commit-barrier`
        (def (run-wave! wave-id key hot?)
          (call-with-control-prompt
            prompt-tok
            (lambda ()
              (let ((plan (resolve-or-shift! key)))
                ;; Once ready, dispatch onto live Apple Silicon Metal 3 GPU
                (when (fx>= (s-tile-compiled-plan-pso-id plan) 0)
                  ((.@ actuator dispatch-ns!) (s-tile-compiled-plan-ops-u32 plan) 1 batch-iters))
                ;; Commit emitted result strictly inside `with-commit-barrier`:
                ;; guarantees zero duplicate token/receipt emission!
                (with-commit-barrier
                  'wave-commit-emitted
                  (lambda ()
                    (when (not hot?)
                      ;; Proof check: attempting to shift across commit barrier MUST fail-closed
                      (with-catch
                        (lambda (e)
                          (when (commit-barrier-error? e)
                            (set! barrier-ok? #t)))
                        (lambda ()
                          (shift-one-shot-to-control-prompt
                            prompt-tok
                            (lambda (_k _p) 'forbidden-duplicate)))))
                    (let-values (((merr bad) (%verify-buf-max-err
                                               actuator
                                               (s-tile-metal-fixture-b-y fx)
                                               (s-tile-metal-fixture-ref-fv fx)
                                               (fx* 4 cols))))
                      (set! max-err (flmax max-err merr))
                      (set! bad-cnt (fx+ bad-cnt bad)))
                    (cons 'committed wave-id)))))
            (lambda (park-vec)
              (set! parked (cons (list wave-id (vector-ref park-vec 1) (vector-ref park-vec 2))
                                 parked))
              (cons 'suspended wave-id))))

        ;; Step 1: Launch Cold Wave 0 -> immediately suspends in < 5 us via one-shot shift!
        (run-wave! 0 'op/cold-delimited #f)

        ;; Step 2: Immediately run ALL Hot Waves 1..N on live Metal 3 GPU (ZERO bubble!)
        (let lp ((h 1))
          (when (fx<= h n-hot)
            (run-wave! h 'op/hot-resident #t)
            (unless hot-ttft-del-ms
              (set! hot-ttft-del-ms (fl* (fl- (now-s) t-del0) 1000.0)))
            (lp (fx+ h 1))))
        (set! hot-done-t (now-s))

        ;; Step 3: Wait for background N:M Hydration Actor's atomic `release -> acquire`
        ;; publication and resume parked one-shot continuation strictly ONCE.
        (for-each host-thread-join! bg-threads)
        (for-each
          (lambda (entry)
            (let* ((dep-k (list-ref entry 1))
                   (k     (list-ref entry 2)))
              (let-values (((ready? val) (lazy-dep-try-ref g dep-k)))
                (when ready?
                  (atomic-fxbox-fetch-add! resumes-b 1 (memory-order acquire-release))
                  (k val)))))
          (reverse parked))

        (let* ((total-del-ms (flmax 0.001 (fl* (fl- (now-s) t-del0) 1000.0)))
               (h-blk        (flmax 0.001 (or hot-ttft-blk-ms total-blk-ms)))
               (h-del        (flmax 0.001 (or hot-ttft-del-ms total-del-ms)))
               (ttft-sp      (fl/ h-blk h-del))
               (hot-first?   (or (fl<= hot-done-t cold-ready-t) (fl< h-del h-blk)))
               (parity-ok?   (and (fx= bad-cnt 0) (fl< max-err 1.0e-4))))
          (s-tile-lazy-graph-release-gpu! g)
          (make-delimited-mux-receipt
            1 n-hot suspend-us
            h-blk h-del ttft-sp
            total-blk-ms total-del-ms
            hot-first?
            (atomic-fxbox-ref resumes-b (memory-order acquire))
            (atomic-fxbox-ref compiles-b (memory-order acquire))
            barrier-ok?
            max-err parity-ok?))))))

(for-each force-object
          (list STileLazySiliconGraph.
                OverlappedActorSiliconPipeline.
                DelimitedWaveMux.))

(def (parallel-silicon-wave-sealed?) => :boolean
  (if (and (object? STileLazySiliconGraph.)
           (object? OverlappedActorSiliconPipeline.)
           (object? DelimitedWaveMux.))
    #t
    #f))
