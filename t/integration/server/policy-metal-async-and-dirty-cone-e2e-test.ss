;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 69 End-to-End Adversarial Suite (`policy-metal-async-and-dirty-cone-e2e-test.ss`):
;;;   1. Zero-C live hardware host OS VM pressure conservative join
;;;      (`hw-memory-sample->emmu-pressure`, `sample-host-os-vm-pressure`,
;;;       `make-host-vm-pressure-kv-tier-handler`) backed by real Mach
;;;      `host_statistics64` + `sysctl kern.memorystatus_vm_pressure_level` FFI.
;;;   2. `REQ-EMMU-58..59` heterogeneous super-wave ping-pong schedule verification &
;;;      real Apple Silicon `ADR-0107` single-slot policy-sealed UMA Metal MPS FFN
;;;      (`400` bounds, `403` forced 64-bit `u32` domain collision with `0-ULP`,
;;;       `commit?: #f` `0-ULP` readonly SSE abort, live SiLU & GeGLU GPU accuracy).
;;;   3. Real multi-layer CPU-EMMU || Metal-GPU UMA ping-pong overlap
;;;      (`execute-policy-sealed-hybrid-uma-pingpong!`): dual micro-batch isolation
;;;      (`mb0` & `mb1`), `commit?: #f` sub-layer sharing telemetry, and live 8-layer
;;;      `3 GDN : 1 GQA` `16` submits == `16` awaits (`15` overlap stages).
;;;   4. Fail-closed exact Merkle proof admission (`audit-policy-layer-radix-receipt`,
;;;      rejecting `reuse-by-partition?: #t` and spoofed per-layer flags with `422`)
;;;      & exact sub-layer 1-ULP `.swap-package!` KV dirty range (`post-kv` vs `pre-kv`).
;;;   5. Multi-tenant diamond-DAG `:std/algorithm/{graph,scc,witness}` audit,
;;;      `O(k log N)` `diff-policy-timeline-witnesses`, tenant-isolated exact
;;;      `compute-policy-swap-dirty-cone`, tamper fail-closed (`422`), and HTTP routes.

(import :std/test
        :std/os/pid
        :clan/poo/object
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/merkle-hybrid-graph
        :tao3k/kontinuum/runtime/emmu-kv/device-async-ffn
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/policy-merkle-prefix
        :tao3k/kontinuum/runtime/residency/policy-device-async-sync
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/delta-strata-control/control-plane
        :tao3k/kontinuum/runtime/residency/features/oopp-wave-sync/wave-sync
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/runtime/residency/features/policy-proof-audit/audit
        :tao3k/kontinuum/runtime/residency/features/policy-proof-audit/types
        :tao3k/kontinuum/runtime/residency/features/policy-proof-audit/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/policy-proof-audit/interface
                   (Feature PolicyProofAuditFeature))
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/proof-audit
        :std/sync/atomic)

(export policy-metal-async-and-dirty-cone-e2e-test)

(def (%synth-f32 n seed scale)
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (modulo (+ (* st 1103515245) 12345) 2147483648))
               (u  (- (/ (exact->inexact (modulo nx 2001)) 1000.0) 1.0)))
          (f32vector-set! v i (* u scale))
          (lp (fx+ i 1) nx))))
    v))

(def (%f32-copy a)
  (let* ((n (f32vector-length a)) (c (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! c i (f32vector-ref a i))
        (lp (fx+ i 1))))
    c))

(def (%f32-exact-eq? a b)
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%cpu-ref-glu x wg wu B M K act)
  (let ((out (make-f32vector (fx* B M) 0.0)))
    (let blp ((b 0))
      (when (fx< b B)
        (let mlp ((m 0))
          (when (fx< m M)
            (let ((g 0.0) (u 0.0) (xb (fx* b K)) (wm (fx* m K)))
              (let klp ((k 0))
                (when (fx< k K)
                  (let ((xv (f32vector-ref x (fx+ xb k))))
                    (set! g (fl+ g (fl* xv (f32vector-ref wg (fx+ wm k)))))
                    (set! u (fl+ u (fl* xv (f32vector-ref wu (fx+ wm k))))))
                  (klp (fx+ k 1))))
              (let ((val (if (fx= act +emmu-mtl-act-silu+)
                           (fl* (fl/ g (fl+ 1.0 (flexp (fl- g)))) u)
                           (let* ((c  (fl* 0.7978845608
                                           (fl+ g (fl* 0.044715 (fl* g (fl* g g))))))
                                  (e2 (flexp (fl* 2.0 c)))
                                  (th (fl/ (fl- e2 1.0) (fl+ e2 1.0))))
                             (fl* (fl* 0.5 (fl* g (fl+ 1.0 th))) u)))))
                (f32vector-set! out (fx+ (fx* b M) m) val)))
            (mlp (fx+ m 1))))
        (blp (fx+ b 1))))
    out))

(def (%f32-max-diff a b)
  (let ((n (f32vector-length a)))
    (let lp ((i 0) (md 0.0))
      (if (fx>= i n)
        md
        (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
          (lp (fx+ i 1) (if (fl> d md) d md)))))))

(def (%fill-block! tok-ids b blk nb bt base-val)
  (let ((off (fx+ (fx* b (fx* nb bt)) (fx* blk bt))))
    (let lp ((i 0))
      (when (fx< i bt)
        (u32vector-set! tok-ids (fx+ off i) (fx+ base-val i))
        (lp (fx+ i 1))))))

(def (%make-tmp-dir (prefix : :string))
  (path-expand (string-append prefix "-" (number->string (getpid)))
               (or (getenv "TMPDIR" #f) "/tmp")))

(def (%rm-rf-dir dir)
  (when (file-exists? dir)
    (for-each
      (lambda (nm)
        (let ((p (path-expand nm dir)))
          (with-catch
            (lambda (_) (%rm-rf-dir p))
            (lambda () (delete-file p)))))
      (with-catch (lambda (_) '()) (lambda () (directory-files dir))))
    (with-catch void (lambda () (delete-directory dir)))))

(def policy-metal-async-and-dirty-cone-e2e-test
  (test-suite "Phase 69: Policy-Sealed UMA Metal Async FFN, Live Host VM Pressure & Dirty-Cone Audit"

    (test-case "1. Zero-C live hardware host OS VM pressure conservative join & SRFI-226 handler"
      ;; Fail-closed on zero/negative total RAM or negative available bytes
      (check (hw-memory-sample->emmu-pressure 0 1073741824 0) => 3)
      (check (hw-memory-sample->emmu-pressure -1024 1073741824 0) => 3)
      (check (hw-memory-sample->emmu-pressure 32768 -1 0) => 3)
      ;; Conservative join: kernel CRITICAL (2) dominates abundant 50% available pages (0)
      (let ((tot-mb 1000)
            (mb     1048576))
        (check (hw-memory-sample->emmu-pressure tot-mb (* 500 mb) 0) => 0)
        (check (hw-memory-sample->emmu-pressure tot-mb (* 500 mb) 1) => 1)
        (check (hw-memory-sample->emmu-pressure tot-mb (* 500 mb) 2) => 2)
        (check (hw-memory-sample->emmu-pressure tot-mb (* 500 mb) 99) => 3)
        (check (hw-memory-sample->emmu-pressure tot-mb (* 500 mb) -5) => 0)
        ;; Low available RAM 5% (extreme=3) dominates NORMAL kernel signal (0)
        (check (hw-memory-sample->emmu-pressure tot-mb (* 50 mb) 0) => 3)
        ;; Boundary antitonicity sweep across 0..1000 MB in steps of 25 MB
        (let lp ((m 0))
          (when (< m 1000)
            (check (>= (hw-memory-sample->emmu-pressure tot-mb (* m mb) 0)
                       (hw-memory-sample->emmu-pressure tot-mb (* (+ m 25) mb) 0))
                   => #t)
            (lp (+ m 25))))
        ;; Kernel pressure monotonicity sweep
        (let klp ((k 0))
          (when (< k 4)
            (check (<= (hw-memory-sample->emmu-pressure tot-mb (* 200 mb) k)
                       (hw-memory-sample->emmu-pressure tot-mb (* 200 mb) (+ k 1)))
                   => #t)
            (klp (+ k 1)))))
      ;; Real Apple Silicon live Mach host_statistics64 + sysctl probe
      (let* ((seen-b (make-atomic-box #f))
             (all-tiers '(fp32-batched-super32 fp16-kv-2d-super32
                          int8-i8mm-kv-2d-super32 mixed-q8-q4-kv-2d-super32))
             (hdl (make-host-vm-pressure-kv-tier-handler
                    recovery-delta-ids-fp16: '(rec-fp16)
                    recovery-delta-ids-int8: '(rec-int8)
                    recovery-delta-ids-mixed-q4: '(rec-mq4)
                    sample-hook: (lambda (s) (atomic-box-set! seen-b s))))
             (choice (with-oopp-effect-policy
                       (list hdl)
                       (lambda () (perform! +emmu-effect-select-kv-tier+ (list 0 all-tiers)))))
             (s (atomic-box-ref seen-b))
             (ep (hash-get s "emmu_pressure"))
             (pp (hash-get s "pct_pressure"))
             (kl (hash-get s "kernel_vm_level")))
        (check (car hdl) => 'emmu/select-kv-tier)
        (check (> (hash-get s "total_ram_mb") 0) => #t)
        (check (and (>= (hash-get s "avail_pct") 0) (<= (hash-get s "avail_pct") 100)) => #t)
        (check (and (>= ep 0) (<= ep 3)) => #t)
        (check (>= ep pp) => #t)
        (check (>= ep (min 3 (max 0 kl))) => #t)
        (let ((exp-pair (cond ((= ep 0) '(fp32-batched-super32 ()))
                              ((= ep 1) '(fp16-kv-2d-super32 (rec-fp16)))
                              ((= ep 2) '(int8-i8mm-kv-2d-super32 (rec-int8)))
                              (else     '(mixed-q8-q4-kv-2d-super32 (rec-mq4))))))
          (check choice => exp-pair))))

    (test-case "2. REQ-EMMU-58..59 ping-pong schedule & policy-sealed ADR-0107 single-slot Metal FFN"
      ;; Schedule verifier: 40L valid (2 slots & 4 slots), plus fail-closed bounds
      (let-values (((ok? code rep) (verify-hetero-pingpong-policy-schedule 40 64 8 2)))
        (check ok? => #t)
        (check code => 200)
        (check (hash-get rep "total_waves") => 80)
        (check (hash-get rep "submits") => 80)
        (check (hash-get rep "awaits") => 80)
        (check (hash-get rep "overlap_stages") => 79)
        (check (hash-get rep "all_disjoint") => #t)
        (check (hash-get rep "window_safe") => #t))
      (let-values (((ok4 _c4 r4) (verify-hetero-pingpong-policy-schedule 8 128 4 4)))
        (check ok4 => #t)
        (check (hash-get r4 "n_slots") => 4)
        (check (hash-get r4 "overlap_stages") => 15))
      (let-values (((b0 c0 _e0) (verify-hetero-pingpong-policy-schedule 0 16 2 2))
                   ((b1 c1 _e1) (verify-hetero-pingpong-policy-schedule 4 16 2 1))
                   ((b2 c2 _e2) (verify-hetero-pingpong-policy-schedule 4 2048 1 2))
                   ((b3 c3 _e3) (verify-hetero-pingpong-policy-schedule 4 1024 16 2)))
        (check (list b0 c0 b1 c1 b2 c2 b3 c3) => '(#f 400 #f 400 #f 400 #f 400)))
      ;; Single-slot policy-sealed ADR-0107 Metal FFN (including real GPU execution on Apple Silicon)
      (let* ((B 8) (M 32) (K 32)
             (wg (%synth-f32 (fx* M K) 101 0.05))
             (wu (%synth-f32 (fx* M K) 202 0.05))
             (x  (%synth-f32 (fx* B K) 303 0.25))
             (o0 (make-f32vector (fx* B M) 7.25))
             (o1 (make-f32vector (fx* B M) -3.5))
             (o0-snap (%f32-copy o0))
             (hi-dom (+ #x100000000 42)))
        ;; 400 invalid inputs
        (let-values (((ok c r) (execute-policy-sealed-metal-async-ffn!
                                 0 x o0 B M K +emmu-mtl-act-silu+ 0 "ps" 42 "ps")))
          (check ok => #f) (check c => 400) (check (hash-get r "gpu_submitted") => #f))
        (let-values (((ok c _r) (execute-policy-sealed-metal-async-ffn!
                                  2 x o0 B M K +emmu-mtl-act-silu+ 42 "ps" 42 "ps")))
          (check ok => #f) (check c => 400))
        (let-values (((ok c _r) (execute-policy-sealed-metal-async-ffn!
                                  0 x o0 B M K 9 42 "ps" 42 "ps")))
          (check ok => #f) (check c => 400))
        ;; 403 forced 64-bit u32 domain collision (2^32 + 42 == 42 mod 2^32) -> 0-ULP preserved!
        (let-values (((ok c r) (execute-policy-sealed-metal-async-ffn!
                                 0 x o0 B M K +emmu-mtl-act-silu+ hi-dom "ps-a" 42 "ps-a")))
          (check ok => #f)
          (check c => 403)
          (check (hash-get r "u32_domain_collided") => #t)
          (check (hash-get r "gpu_submitted") => #f)
          (check (hash-get r "out_mutated") => #f)
          (check (%f32-exact-eq? o0 o0-snap) => #t))
        ;; 403 LoRA policy seal drift on same tenant -> 0-ULP preserved!
        (let-values (((ok c r) (execute-policy-sealed-metal-async-ffn!
                                 0 x o0 B M K +emmu-mtl-act-silu+ 42 "ps-a" 42 "ps-b")))
          (check ok => #f)
          (check c => 403)
          (check (hash-get r "out_mutated") => #f)
          (check (%f32-exact-eq? o0 o0-snap) => #t))
        ;; 200 readonly SSE abort (`commit?: #f`) -> 0-ULP preserved!
        (let-values (((ok c r) (execute-policy-sealed-metal-async-ffn!
                                 0 x o0 B M K +emmu-mtl-act-silu+ 42 "ps-a" 42 "ps-a"
                                 commit?: #f)))
          (check ok => #t)
          (check c => 200)
          (check (hash-get r "gpu_submitted") => #f)
          (check (hash-get r "committed") => #f)
          (check (%f32-exact-eq? o0 o0-snap) => #t))
        ;; Real Metal MPS GPU execution (SiLU on slot 0 with 64-bit domain, GeGLU on slot 1)
        (when (emmu-metal-async-ffn-available?)
          (init-emmu-metal-async-ffn-pool! B M K wg wu)
          (let-values (((ok0 c0 r0) (execute-policy-sealed-metal-async-ffn!
                                      0 x o0 B M K +emmu-mtl-act-silu+
                                      hi-dom "ps-a" hi-dom "ps-a"))
                       ((ok1 c1 r1) (execute-policy-sealed-metal-async-ffn!
                                      1 x o1 B M K +emmu-mtl-act-geglu+
                                      42 "ps-b" 42 "ps-b")))
            (check (list ok0 c0 ok1 c1) => '(#t 200 #t 200))
            (check (hash-get r0 "c11_domain_u32") => 42)
            (check (hash-get r0 "gpu_submitted") => #t)
            (check (hash-get r1 "gpu_submitted") => #t)
            (let ((ref0 (%cpu-ref-glu x wg wu B M K +emmu-mtl-act-silu+))
                  (ref1 (%cpu-ref-glu x wg wu B M K +emmu-mtl-act-geglu+)))
              (check (fl< (%f32-max-diff o0 ref0) 5.0e-3) => #t)
              (check (fl< (%f32-max-diff o1 ref1) 5.0e-3) => #t))))))

    (test-case "3. Multi-layer hybrid CPU-EMMU || Metal-GPU UMA ping-pong & dual-MB isolation"
      (let* ((nl 8) (B-mb 8) (M-ffn 32) (K-dim 32) (slices 4)
             (sched (make-periodic-hybrid-layer-schedule nl 3)) ;; 6 GDN + 2 GQA
             (rdom  (make-u32vector (fx* B-mb 2) 77))
             (plan  (compile-emmu-hybrid-layer-graph-plan sched (fx* B-mb 2) B-mb 77 rdom 4 4 slices))
             (pool  (create-worker-slab-pool slices))
             (wg    (%synth-f32 (fx* M-ffn K-dim) 401 0.04))
             (wu    (%synth-f32 (fx* M-ffn K-dim) 402 0.04))
             (x0    (%synth-f32 (fx* B-mb K-dim) 403 0.20))
             (x1    (%synth-f32 (fx* B-mb K-dim) 404 0.22))
             (o0    (make-f32vector (fx* B-mb M-ffn) 1.5))
             (o1    (make-f32vector (fx* B-mb M-ffn) -2.5))
             (o0-s  (%f32-copy o0))
             (o1-s  (%f32-copy o1))
             (gdn-c (make-u32vector (fx* nl (fx* 2 slices)) 0))
             (gqa-c (make-u32vector (fx* nl (fx* 2 slices)) 0))
             (gdn-fn (lambda (L mb sidx)
                       (let ((idx (fx+ (fx* L (fx* 2 slices)) (fx+ (fx* mb slices) sidx))))
                         (u32vector-set! gdn-c idx (fx+ (u32vector-ref gdn-c idx) 1)))))
             (gqa-fn (lambda (L mb sidx)
                       (let ((idx (fx+ (fx* L (fx* 2 slices)) (fx+ (fx* mb slices) sidx))))
                         (u32vector-set! gqa-c idx (fx+ (u32vector-ref gqa-c idx) 1)))))
             (sum-u32 (lambda (v)
                        (let lp ((i 0) (acc 0))
                          (if (fx>= i (u32vector-length v))
                            acc
                            (lp (fx+ i 1) (fx+ acc (u32vector-ref v i)))))))
             (hi77 (+ #x100000000 77))
             (kv0 (vector "k0" "k1" "k2" "k3" "k4" "k5" "k6" "k7"))
             (kv1 (vector "k0" "k1" "k2" "X3" "X4" "X5" "X6" "X7"))
             (ex0 (vector "e0" "e1" "e2" "e3" "e4" "e5" "e6" "e7"))
             (ex1 (vector "e0" "e1" "Y2" "Y3" "Y4" "Y5" "Y6" "Y7")))
        ;; mb0 forced u32 collision -> 403, 0 CPU slice calls, 0 GPU submits, 0-ULP!
        (let-values (((ok c r) (execute-policy-sealed-hybrid-uma-pingpong!
                                 plan pool gdn-fn gqa-fn x0 x1 o0 o1 B-mb M-ffn K-dim
                                 +emmu-mtl-act-silu+ hi77 "ps" 77 "ps" 77 "ps"
                                 emmu-slices: slices)))
          (check ok => #f) (check c => 403)
          (check (hash-get r "rejected_microbatch") => 0)
          (check (hash-get r "u32_domain_collided") => #t)
          (check (hash-get r "cpu_emmu_calls") => 0)
          (check (sum-u32 gdn-c) => 0) (check (sum-u32 gqa-c) => 0)
          (check (%f32-exact-eq? o0 o0-s) => #t))
        ;; mb1 policy_seal drift -> 403, rejected_microbatch=1, 0 CPU/GPU calls!
        (let-values (((ok c r) (execute-policy-sealed-hybrid-uma-pingpong!
                                 plan pool gdn-fn gqa-fn x0 x1 o0 o1 B-mb M-ffn K-dim
                                 +emmu-mtl-act-silu+ 77 "ps" 77 "ps-drift" 77 "ps"
                                 emmu-slices: slices)))
          (check ok => #f) (check c => 403)
          (check (hash-get r "rejected_microbatch") => 1)
          (check (hash-get r "gpu_ffn_calls") => 0)
          (check (sum-u32 gdn-c) => 0) (check (sum-u32 gqa-c) => 0))
        ;; commit?: #f readonly abort reports sub-layer KV (3) vs FFN exit (2) sharing & 0-ULP!
        (let-values (((ok c r) (execute-policy-sealed-hybrid-uma-pingpong!
                                 plan pool gdn-fn gqa-fn x0 x1 o0 o1 B-mb M-ffn K-dim
                                 +emmu-mtl-act-silu+ 77 "ps" 77 "ps" 77 "ps"
                                 emmu-slices: slices
                                 mb0-kv-seals: kv0 mb1-kv-seals: kv1
                                 mb0-exit-seals: ex0 mb1-exit-seals: ex1
                                 commit?: #f)))
          (check ok => #t) (check c => 200)
          (check (hash-get r "committed") => #f)
          (check (hash-get r "overlap_stages") => 15)
          (check (hash-get r "kv_shared_layers") => 3)
          (check (hash-get r "kv_first_divergent") => 3)
          (check (hash-get r "ffn_shared_layers") => 2)
          (check (hash-get r "ffn_first_divergent") => 2)
          (check (sum-u32 gdn-c) => 0) (check (sum-u32 gqa-c) => 0)
          (check (%f32-exact-eq? o0 o0-s) => #t)
          (check (%f32-exact-eq? o1 o1-s) => #t))
        ;; Real hardware 8-layer CPU fan-out || Metal 19-core GPU ping-pong overlap!
        (when (emmu-metal-async-ffn-available?)
          (init-emmu-metal-async-ffn-pool! B-mb M-ffn K-dim wg wu)
          (let-values (((ok c r) (execute-policy-sealed-hybrid-uma-pingpong!
                                   plan pool gdn-fn gqa-fn x0 x1 o0 o1 B-mb M-ffn K-dim
                                   +emmu-mtl-act-silu+ 77 "ps" 77 "ps" 77 "ps"
                                   emmu-slices: slices
                                   mb0-kv-seals: kv0 mb1-kv-seals: kv1
                                   mb0-exit-seals: ex0 mb1-exit-seals: ex1
                                   commit?: #t)))
            (check ok => #t) (check c => 200)
            (check (hash-get r "committed") => #t)
            (check (hash-get r "cpu_emmu_calls") => 16)
            (check (hash-get r "gpu_ffn_calls") => 16)
            (check (hash-get r "submits") => 16)
            (check (hash-get r "awaits") => 16)
            (check (hash-get r "overlap_stages") => 15)
            ;; 6 GDN layers * 2 micro-batches * 4 slices = 48; 2 GQA * 2 * 4 = 16
            (check (sum-u32 gdn-c) => 48)
            (check (sum-u32 gqa-c) => 16)
            (check (fl< (%f32-max-diff o0 (%cpu-ref-glu x0 wg wu B-mb M-ffn K-dim +emmu-mtl-act-silu+)) 5.0e-3) => #t)
            (check (fl< (%f32-max-diff o1 (%cpu-ref-glu x1 wg wu B-mb M-ffn K-dim +emmu-mtl-act-silu+)) 5.0e-3) => #t)))))

    (test-case "4. Fail-closed exact Merkle radix proof admission & sub-layer 1-ULP swap dirty range"
      (let* ((tmp   (%make-tmp-dir "kont-p69-s4"))
             (d-m2a (path-expand "m2a" tmp))
             (d-m2b (path-expand "m2b" tmp))
             (d-m3a (path-expand "m3a" tmp))
             (d-m3b (path-expand "m3b" tmp))
             (d-q2a (path-expand "q2a" tmp))
             (d-q2b (path-expand "q2b" tmp))
             (d-lma (path-expand "lma" tmp))
             (d-lmb (path-expand "lmb" tmp))
             (cp    (make-delta-strata-control-plane 80000 #t))
             (a1    (%synth-f32 32 11 0.04))
             (b1    (%synth-f32 32 13 0.04))
             (a1-1u (%f32-copy a1))
             (nb 4) (bt 4)
             (toks  (make-u32vector (fx* 2 (fx* nb bt)) 0))
             (doms  (u32vector 10 10))
             (sched8 (make-periodic-hybrid-layer-schedule 8 3)))
        ;; Introduce tiny single-weight perturbation (1-ULP-scale hot-swap keeping same norm band)
        (f32vector-set! a1-1u 0 (fl+ (f32vector-ref a1-1u 0) 1.0e-5))
        (let klp ((blk 0))
          (when (fx< blk nb)
            (%fill-block! toks 0 blk nb bt (fx+ 100 (fx* blk 10)))
            (%fill-block! toks 1 blk nb bt (if (fx< blk 3) (fx+ 100 (fx* blk 10)) 8888))
            (klp (fx+ blk 1))))
        (unwind-protect
          (begin
            (create-directory tmp)
            (let ((mk-pkg (lambda (dir pfx tmod av bv)
                            (write-peft-adapter-package! dir
                              (list (hash ("prefix" pfx) ("dtype" "F32") ("rank" 2)
                                          ("d_in" 16) ("d_out" 16) ("a_f32" av) ("b_f32" bv)))
                              default-rank: 2 default-alpha: 2.0 target-modules: (list tmod)))))
              (mk-pkg d-m2a "base_model.model.model.layers.2.mlp.gate_proj" "gate_proj" a1 b1)
              (mk-pkg d-m2b "base_model.model.model.layers.2.mlp.gate_proj" "gate_proj" a1-1u b1)
              (mk-pkg d-m3a "base_model.model.model.layers.3.mlp.down_proj" "down_proj" a1 b1)
              (mk-pkg d-m3b "base_model.model.model.layers.3.mlp.down_proj" "down_proj" a1-1u b1)
              (mk-pkg d-q2a "base_model.model.model.layers.2.self_attn.q_proj" "q_proj" a1 b1)
              (mk-pkg d-q2b "base_model.model.model.layers.2.self_attn.q_proj" "q_proj" a1-1u b1)
              (mk-pkg d-lma "base_model.model.lm_head" "lm_head" a1 b1)
              (mk-pkg d-lmb "base_model.model.lm_head" "lm_head" a1-1u b1))
            (let-values (((o1 _c1 _r1) (.call cp .load-package! d-m2a 'm2 10))
                         ((o2 _c2 _r2) (.call cp .load-package! d-m3a 'm3 10))
                         ((o3 _c3 _r3) (.call cp .load-package! d-q2a 'q2 10))
                         ((o4 _c4 _r4) (.call cp .load-package! d-lma 'lm 10)))
              (check (and o1 o2 o3 o4) => #t))
            ;; 4A. Exact vs partition-reused radix proof witness admission
            (let-values (((_o1 _c1 f-base8) (.call cp .layer-prefix-fingerprints "qwen" 10 8))
                         ((_o2 _c2 f-lm8)   (.call cp .layer-prefix-fingerprints "qwen:lm" 10 8)))
              (let* ((seals (list (hash-get f-base8 "layer_prefix_seals")
                                  (hash-get f-lm8   "layer_prefix_seals")))
                     (r-fast (seal-and-dedup-layer-causal-radix!
                               toks doms seals 2 nb bt sched8
                               verify-exact-tokens?: #t reuse-by-partition?: #t))
                     (r-exact (seal-and-dedup-layer-causal-radix!
                                toks doms seals 2 nb bt sched8
                                verify-exact-tokens?: #t reuse-by-partition?: #f)))
                (check (hash-get r-fast "c11_seal_calls") => 2)
                (check (hash-get r-fast "hashes_layer_exact") => #f)
                (let-values (((okf cf rf) (audit-policy-layer-radix-receipt r-fast)))
                  (check okf => #f) (check cf => 422)
                  (check (hash-get rf "error") => "non-exact-partition-reused-hashes"))
                ;; Adversarial spoof: flip top-level flag to #t while per-layer remains reused
                (let ((spoof (hash-copy r-fast)))
                  (hash-put! spoof "hashes_layer_exact" #t)
                  (let-values (((oks cs _rs) (audit-policy-layer-radix-receipt spoof)))
                    (check oks => #f) (check cs => 422)))
                ;; Exact hashes admitted into persistent WitnessTree
                (let-values (((oke ce re) (audit-policy-layer-radix-receipt r-exact)))
                  (check oke => #t) (check ce => 200)
                  (check (hash-get re "witness_size") => 8)
                  (check (hash-get re "hashes_layer_exact") => #t)
                  (check (> (string-length (hash-get re "witness_root_digest")) 0) => #t))))
            ;; 4B. Sub-layer KV dirty ranges across real 1-ULP .swap-package! mutations (4L model)
            (let-values (((_a1 _b1 fm2-old) (.call cp .layer-prefix-fingerprints "qwen:m2" 10 4 sublayer-kv-split?: #t))
                         ((_a2 _b2 fm3-old) (.call cp .layer-prefix-fingerprints "qwen:m3" 10 4 sublayer-kv-split?: #t))
                         ((_a3 _b3 fq2-old) (.call cp .layer-prefix-fingerprints "qwen:q2" 10 4 sublayer-kv-split?: #t))
                         ((_a4 _b4 flm-old) (.call cp .layer-prefix-fingerprints "qwen:lm" 10 4 sublayer-kv-split?: #t)))
              (let-values (((s1 _sc1 _sr1) (.call cp .swap-package! 'm2 d-m2b 'm2 10))
                           ((s2 _sc2 _sr2) (.call cp .swap-package! 'm3 d-m3b 'm3 10))
                           ((s3 _sc3 _sr3) (.call cp .swap-package! 'q2 d-q2b 'q2 10))
                           ((s4 _sc4 _sr4) (.call cp .swap-package! 'lm d-lmb 'lm 10)))
                (check (and s1 s2 s3 s4) => #t))
              (let-values (((_n1 _m1 fm2-new) (.call cp .layer-prefix-fingerprints "qwen:m2" 10 4 sublayer-kv-split?: #t))
                           ((_n2 _m2 fm3-new) (.call cp .layer-prefix-fingerprints "qwen:m3" 10 4 sublayer-kv-split?: #t))
                           ((_n3 _m3 fq2-new) (.call cp .layer-prefix-fingerprints "qwen:q2" 10 4 sublayer-kv-split?: #t))
                           ((_n4 _m4 flm-new) (.call cp .layer-prefix-fingerprints "qwen:lm" 10 4 sublayer-kv-split?: #t)))
                ;; Post-KV layer 2: layers 0,1,2 clean (3), only layer 3 dirty (1)!
                (let-values (((ok _ r) (compute-sublayer-kv-dirty-range fm2-old fm2-new)))
                  (check ok => #t)
                  (check (hash-get r "dirty_exit_from_layer") => 2)
                  (check (hash-get r "dirty_kv_from_layer") => 3)
                  (check (hash-get r "clean_kv_layers") => 3)
                  (check (hash-get r "dirty_kv_layers") => 1)
                  (check (hash-get r "post_kv_swap_saved_layer") => #t))
                ;; Post-KV final layer 3: ALL 4 KV layers clean (0 dirty)!
                (let-values (((ok _ r) (compute-sublayer-kv-dirty-range fm3-old fm3-new)))
                  (check ok => #t)
                  (check (hash-get r "dirty_exit_from_layer") => 3)
                  (check (hash-get r "dirty_kv_from_layer") => -1)
                  (check (hash-get r "clean_kv_layers") => 4)
                  (check (hash-get r "dirty_kv_layers") => 0)
                  (check (hash-get r "post_kv_swap_saved_layer") => #t))
                ;; Pre-KV layer 2: layers 0,1 clean (2), layers 2,3 dirty (2)!
                (let-values (((ok _ r) (compute-sublayer-kv-dirty-range fq2-old fq2-new)))
                  (check ok => #t)
                  (check (hash-get r "dirty_exit_from_layer") => 2)
                  (check (hash-get r "dirty_kv_from_layer") => 2)
                  (check (hash-get r "clean_kv_layers") => 2)
                  (check (hash-get r "dirty_kv_layers") => 2)
                  (check (hash-get r "post_kv_swap_saved_layer") => #f))
                ;; lm_head swap: 0 backbone KV dirty, 0 exit dirty
                (let-values (((ok _ r) (compute-sublayer-kv-dirty-range flm-old flm-new)))
                  (check ok => #t)
                  (check (hash-get r "clean_kv_layers") => 4)
                  (check (hash-get r "dirty_kv_layers") => 0)
                  (check (hash-get r "dirty_exit_from_layer") => -1)))))
          (%rm-rf-dir tmp))))

    (test-case "5. Multi-tenant diamond-DAG Merkle audit, witness diff, dirty-cone & HTTP routes"
      (let* ((tmp   (%make-tmp-dir "kont-p69-s5"))
             (d-sa1 (path-expand "sa1" tmp))
             (d-sa2 (path-expand "sa2" tmp))
             (d-cb  (path-expand "cb"  tmp))
             (d-tb  (path-expand "tb"  tmp))
             (cp    (make-delta-strata-control-plane 80000 #t))
             (tl    (make-policy-bound-timeline))
             (a1    (%synth-f32 32 31 0.03))
             (b1    (%synth-f32 32 37 0.03))
             (a2    (%f32-copy a1))
             (c1    (%synth-f32 32 41 0.03)))
        (f32vector-set! a2 3 (fl+ (f32vector-ref a2 3) 2.0e-5))
        (unwind-protect
          (begin
            (create-directory tmp)
            (let ((mk (lambda (dir pfx tmod av bv)
                        (write-peft-adapter-package! dir
                          (list (hash ("prefix" pfx) ("dtype" "F32") ("rank" 2)
                                      ("d_in" 16) ("d_out" 16) ("a_f32" av) ("b_f32" bv)))
                          default-rank: 2 default-alpha: 2.0 target-modules: (list tmod)))))
              (mk d-sa1 "base_model.model.model.layers.2.mlp.gate_proj" "gate_proj" a1 b1)
              (mk d-sa2 "base_model.model.model.layers.2.mlp.gate_proj" "gate_proj" a2 b1)
              (mk d-cb  "base_model.model.model.layers.1.mlp.up_proj"   "up_proj"   c1 b1)
              (mk d-tb  "base_model.model.model.layers.2.mlp.gate_proj" "gate_proj" a1 b1))
            (let-values (((o1 _c1 _r1) (.call cp .load-package! d-sa1 'swap_a  101))
                         ((o2 _c2 _r2) (.call cp .load-package! d-cb  'clean_b 101))
                         ((o3 _c3 _r3) (.call cp .load-package! d-tb  'other_t 202)))
              (check (and o1 o2 o3) => #t))
            ;; Record Tenant 101 diamond DAG:
            ;;   main:1 (base) -> main:2 (base:swap_a)
            ;;   side forks main@1 -> side:2 (base:clean_b)
            ;;   child forks main@2 -> child:3 (base:clean_b)
            ;;   merged materializes child + side -> merged:1 (copy main:1), merged:2 (dual-parent!)
            (let-values (((_lo1 _lc1 lfp-old) (.call cp .layer-prefix-fingerprints "qwen:swap_a" 101 4 sublayer-kv-split?: #t))
                         ((_fo1 _fc1 fp-sa1)  (.call cp .policy-fingerprint "qwen:swap_a" 101)))
              (let ((sa1-dig (hash-get (car (hash-get fp-sa1 "bundle_seals")) "content_fnv64")))
                (.call tl .record-turn! "main" 16 "qwen" 101 cp)
                (.call tl .record-turn! "main" 32 "qwen:swap_a" 101 cp)
                (.call tl .fork-branch! "main" 1 "side" 101)
                (.call tl .record-turn! "side" 48 "qwen:clean_b" 101 cp)
                (.call tl .fork-branch! "main" 2 "child" 101)
                (.call tl .record-turn! "child" 64 "qwen:clean_b" 101 cp)
                (let-values (((mok mc _mr) (.call tl .merge-branches!
                                                 "merged" "child" "side" 101 cp
                                                 materialize?: #t)))
                  (check (list mok mc) => '(#t 200)))
                ;; Add sealed prune edge for Tenant 101
                (let-values (((pok pc _pr) (.call tl .record-prune-edge!
                                                  "merged" "side" "child" 2 101
                                                  "qwen:clean_b" "ps-keep"
                                                  "qwen:swap_a"  "ps-drop")))
                  (check (list pok pc) => '(#t 200)))
                ;; Tenant 202 noisy neighbor timeline (2 turns)
                (.call tl .record-turn! "tb" 16 "qwen" 202 cp)
                (.call tl .record-turn! "tb" 32 "qwen:other_t" 202 cp)
                ;; Full DAG Merkle audit
                (let-values (((aok ac aud1) (audit-policy-timeline-merkle-dag tl)))
                  (check (list aok ac) => '(#t 200))
                  (check (hash-get aud1 "node_count") => 11)
                  (check (hash-get aud1 "scc_acyclic") => #t)
                  (check (hash-get aud1 "scc_count") => 11)
                  (check (boolean? (hash-get aud1 "acyclic_fast")) => #t)
                  (check (hash-get aud1 "all_seals_valid") => #t)
                  (check (hash-get aud1 "chain_valid") => #t)
                  (check (hash-get aud1 "prune_edge_count") => 1)
                  ;; Equal witness diff -> 0
                  (let-values (((dok _ dr) (diff-policy-timeline-witnesses aud1 aud1)))
                    (check dok => #t) (check (hash-get dr "diff_count") => 0))
                  ;; Swap swap_a with 1-ULP perturbation & compute exact dirty cone!
                  (let-values (((sok _sc _sr) (.call cp .swap-package! 'swap_a d-sa2 'swap_a 101)))
                    (check sok => #t))
                  (let-values (((_ln1 _lc1 lfp-new) (.call cp .layer-prefix-fingerprints "qwen:swap_a" 101 4 sublayer-kv-split?: #t))
                               ((_fn1 _fc1 fp-sa2)  (.call cp .policy-fingerprint "qwen:swap_a" 101)))
                    (let ((sa2-dig (hash-get (car (hash-get fp-sa2 "bundle_seals")) "content_fnv64")))
                      (check (equal? sa1-dig sa2-dig) => #f)
                      ;; Unchanged digest -> 0 dirty nodes!
                      (let-values (((uok uc ur) (compute-policy-swap-dirty-cone
                                                  tl bundle-id: 'swap_a
                                                  new-content-fnv64: sa1-dig
                                                  domain-tag: 101)))
                        (check (list uok uc) => '(#t 200))
                        (check (hash-get ur "dirty_count") => 0)
                        (check (hash-get ur "clean_count") => 11))
                      ;; Changed digest -> exact transitive diamond dirty cone!
                      (let-values (((cok cc cr) (compute-policy-swap-dirty-cone
                                                  tl bundle-id: 'swap_a
                                                  new-content-fnv64: sa2-dig
                                                  domain-tag: 101
                                                  old-layer-fp: lfp-old
                                                  new-layer-fp: lfp-new)))
                        (check (list cok cc) => '(#t 200))
                        (check (hash-get cr "seed_nodes") => '("child:2" "main:2"))
                        (check (hash-get cr "dirty_cone_nodes")
                               => '("child:2" "child:3" "main:2" "merged:2"))
                        (check (hash-get cr "dirty_count") => 4)
                        (check (hash-get cr "clean_count") => 7)
                        (check (+ (hash-get cr "dirty_count") (hash-get cr "clean_count")) => 11)
                        (check (hash-get cr "clean_sessions") => '("side" "tb"))
                        (check (hash-get cr "tenant_isolated") => #t)
                        (let ((skv (hash-get cr "sublayer_kv_dirty")))
                          (check (hash-get skv "clean_kv_layers") => 3)
                          (check (hash-get skv "dirty_kv_layers") => 1)))
                      ;; HTTP proof routes
                      (let-values (((hc1 _ct1 b1-s) (dispatch-policy-proof-audit-route
                                                      tl "GET" "/v1/timelines/audit" ""))
                                   ((hc2 _ct2 b2-s) (dispatch-policy-proof-audit-route
                                                      tl "POST" "/v1/timelines/dirty-cone"
                                                      (tl-to-json (hash ("bundle_id" "swap_a")
                                                                        ("new_content_fnv64" sa2-dig)
                                                                        ("domain_tag" 101))))))
                        (let ((j1 (tl-parse-json b1-s))
                              (j2 (tl-parse-json b2-s)))
                          (check hc1 => 200) (check (hash-get j1 "chain_valid") => #t)
                          (check hc2 => 200) (check (hash-get j2 "dirty_count") => 4)
                          (check (hash-get j2 "tenant_isolated") => #t)))
                      (check (dispatch-policy-proof-audit-route tl "GET" "/v1/other" "") => #f)
                      ;; Adversarial 1-byte tamper on tb:2 -> 422 fail-closed + exact O(k log N) witness diff!
                      (let* ((tb-hist (.call tl .session-history "tb"))
                             (tb2     (cadr tb-hist))
                             (orig-ps (hash-get tb2 "policy_seal")))
                        (hash-put! tb2 "policy_seal" "deadbeef00000000")
                        (let-values (((tok tc aud-bad) (audit-policy-timeline-merkle-dag tl))
                                     ((dok2 dc2 _dr2)  (compute-policy-swap-dirty-cone
                                                         tl bundle-id: 'swap_a domain-tag: 101)))
                          (check (list tok tc) => '(#f 422))
                          (check (hash-get aud-bad "bad_chains") => 1)
                          (check (list dok2 dc2) => '(#f 422))
                          (let-values (((wok _ wr) (diff-policy-timeline-witnesses aud1 aud-bad)))
                            (check wok => #t)
                            (check (hash-get wr "diff_keys") => '("tb:2"))))
                        (hash-put! tb2 "policy_seal" orig-ps))
                      ;; Adversarial 1-byte tamper on prune_edge -> 422 fail-closed!
                      (let* ((pedges (hash-get (.call tl .summary) "prune_edges"))
                             (pe0    (car pedges))
                             (orig-s (hash-get pe0 "prune_fnv64_seal")))
                        (hash-put! pe0 "prune_fnv64_seal" "0000000000000000")
                        (let-values (((pok2 pc2 paud) (audit-policy-timeline-merkle-dag tl)))
                          (check (list pok2 pc2) => '(#f 422))
                          (check (hash-get paud "bad_prune_edges") => 1))
                        (hash-put! pe0 "prune_fnv64_seal" orig-s))))))))
          (%rm-rf-dir tmp))
        ;; Verify `(residency +policy-proof-audit)` Yuanxu Feature & `:std/interface` contract:
        (let ((iface (make-policy-proof-audit-iface)))
          (check (.@ PolicyProofAuditFeature requires) => '(emmu-kv/dag-sealing residency/ascent-policy-cone))
          (check (PolicyProofAuditIface? iface) => #t)
          (let-values (((ok? code _rep) (&PolicyProofAuditIface-audit-layer-radix-receipt iface #f)))
            (check (list ok? code) => '(#f 400))))
        (displayln "PHASE69_E2E_OK metal_async_ffn_available=" (emmu-metal-async-ffn-available?))))))
