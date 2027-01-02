;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 71 Real-Hardware Adversarial E2E Qualification Suite:
;;;   1. `ADR-0108` self-process RSS OOM + live-RAM dual-gate admission & `sse-bridge` re-export parity.
;;;   2. `REQ-IDWR-58` Darwin pressure-adaptive zero-copy MoE mode selector & SRFI-226 effect handler.
;;;   3. `ADR-0108` policy-sealed 8Q SMMLA tree GQA (`u32` collision `403`, RT-1 `422`, `1W == 4W` 0-ULP).
;;;   4. `ADR-0108` policy-sealed batched `Q8_0` I8MM `8x2` GDN + `ATTN-2` (`u32` collision `403`, `1W == 4W`).
;;;   5. `REQ-EMMU-62..63` epistemic Shared-Only bypass (`K=0`), `Audit-0ULP`, hot-set ExFold-2 & survival.
;;;   6. Real Metal UMA dual-LoRA post-KV residual overlay + raw-content FNV-64 snapshot audit cache.

(import :std/test
        :std/misc/ports
        (only-in :clan/poo/object .call .cc .o)
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/int-matmul-kv-executor
        :tao3k/kontinuum/runtime/emmu-kv/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu-kv/spec-tree-verify
        :tao3k/kontinuum/runtime/emmu-kv/batched-tree-emmu
        :tao3k/kontinuum/runtime/emmu-kv/merkle-hybrid-graph
        :tao3k/kontinuum/runtime/emmu-kv/device-async-ffn
        :tao3k/kontinuum/runtime/oopp-prefill/objects
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        :tao3k/kontinuum/runtime/residency/policy-device-async-sync
        :tao3k/kontinuum/runtime/residency/policy-batched-tree-epistemic-sync
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        (prefix-in :tao3k/kontinuum/runtime/residency/features/pressure-policy/policy pp-)
        :tao3k/kontinuum/runtime/residency/features/oopp-wave-sync/wave-sync
        :tao3k/kontinuum/runtime/residency/features/delta-strata-control/control-plane
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/incremental-witness
        :tao3k/kontinuum/runtime/residency/features/incremental-witness/witness)

(export batched-tree-epistemic-oom-e2e-test)

(def +fp16-pos-half+  #x3800)
(def +fp16-neg-half+  #xB800)
(def +fp16-pos-small+ #x211E)
(def +fp16-neg-small+ #xA11E)
(def +gib+ (* 1024 1048576))

(def (%f32-copy (v : :f32vector))
  (let* ((n (f32vector-length v))
         (c (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! c i (f32vector-ref v i))
        (lp (fx+ i 1))))
    c))

(def (%f32-exact-eq? (a : :f32vector) (b : :f32vector))
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%f32-max-diff (a : :f32vector) (b : :f32vector))
  (let ((n (f32vector-length a)))
    (let lp ((i 0) (md 0.0))
      (if (fx>= i n) md
        (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
          (lp (fx+ i 1) (if (fl> d md) d md)))))))

(def (%synth-f32 (n : :fixnum) (seed : :fixnum) (amp : :flonum))
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! v i (fl* amp (flsin (fl* (exact->inexact (fx+ i seed)) 0.037))))
        (lp (fx+ i 1))))
    v))

(def (%make-tmp-dir (tag : :string))
  (let ((base (or (getenv "TMPDIR" #f) "/tmp")))
    (path-expand (string-append tag "-" (number->string (##os-getpid)) "-"
                                (number->string (inexact->exact (floor (* 1000.0 (time->seconds (current-time)))))))
                 base)))

(def (%rm-rf-dir (dir : :string))
  (when (file-exists? dir)
    (with-catch (lambda (_e) #f)
      (lambda ()
        (for-each
          (lambda (name)
            (let ((p (path-expand name dir)))
              (when (file-exists? p) (delete-file p))))
          (directory-files dir))
        (delete-directory dir)))))

(def (%replace-first-substr (s : :string) (needle : :string) (repl : :string))
  (let ((sn (string-length s))
        (nn (string-length needle)))
    (let lp ((i 0))
      (cond
       ((fx> (fx+ i nn) sn) (error "needle not found in snapshot" needle))
       ((string=? (substring s i (fx+ i nn)) needle)
        (string-append (substring s 0 i) repl (substring s (fx+ i nn) sn)))
       (else (lp (fx+ i 1)))))))

(def (%ref-lora-delta-row (af : :f32vector) (bf : :f32vector) (sc : :flonum)
                          (r : :fixnum) (din : :fixnum) (dout : :fixnum)
                          (x : :f32vector) (row : :fixnum) (col : :fixnum))
  (let lp-k ((k 0) (acc 0.0))
    (if (fx>= k r)
      (fl* sc acc)
      (let ((dot-ax (let lp-j ((j 0) (s 0.0))
                      (if (fx>= j din) s
                        (lp-j (fx+ j 1)
                              (fl+ s (fl* (f32vector-ref af (fx+ (fx* k din) j))
                                          (f32vector-ref x (fx+ (fx* row din) j)))))))))
        (lp-k (fx+ k 1) (fl+ acc (fl* (f32vector-ref bf (fx+ (fx* col r) k)) dot-ax)))))))

(def batched-tree-epistemic-oom-e2e-test
  (test-suite "Phase 71: ADR-0108 Batched Tree, REQ-EMMU-62..63 Epistemic Bypass, Self-RSS OOM & Dual-LoRA"

    (test-case "1. ADR-0108 self-RSS OOM + live-RAM dual-gate admission & sse-bridge re-exports"
      ;; Transparent re-export identity (zero import churn for existing callers).
      (check (eq? evaluate-ram-adapter-admission pp-evaluate-live-ram-adapter-admission) => #t)
      (check (eq? evaluate-adapter-oom-rss-admission  pp-evaluate-adapter-oom-rss-admission) => #t)
      (check (eq? select-zerocopy-moe-pressure-mode   pp-select-zerocopy-moe-pressure-mode) => #t)
      (check (eq? +emmu-effect-select-zerocopy-mode+  'emmu/select-zerocopy-mode) => #t)
      ;; Live real-hardware native C11 proc_pidinfo + hw.memsize probe.
      (let ((live-rss (sample-process-rss-oom-budget rss-limit-pct: 75)))
        (check (> (hash-get live-rss "pid") 0) => #t)
        (check (> (hash-get live-rss "rss_bytes") 0) => #t)
        (check (> (hash-get live-rss "host_total_bytes") 0) => #t)
        (check (> (hash-get live-rss "rss_limit_bytes") 0) => #t))
      (let ((ok-host (hash ("avail_ram_bytes" (* 16 +gib+)) ("emmu_pressure" 0) ("avail_pct" 50)))
            (crit-h  (hash ("avail_ram_bytes" (* 16 +gib+)) ("emmu_pressure" 2) ("avail_pct" 50)))
            (low-h   (hash ("avail_ram_bytes" (* 2 +gib+))  ("emmu_pressure" 1) ("avail_pct" 18)))
            (tot32   (* 32 +gib+)))
        ;; Invalid bounds -> 400
        (let-values (((o0 c0 _r0) (evaluate-adapter-oom-rss-admission 0 1024 sample: ok-host))
                     ((o1 c1 _r1) (evaluate-adapter-oom-rss-admission 128 0 sample: ok-host))
                     ((o2 c2 _r2) (evaluate-adapter-oom-rss-admission 128 1024 rss-limit-pct: 0 sample: ok-host))
                     ((o3 c3 _r3) (evaluate-adapter-oom-rss-admission 128 1024 rss-limit-pct: 96 sample: ok-host)))
          (check (list o0 c0 o1 c1 o2 c2 o3 c3) => '(#f 400 #f 400 #f 400 #f 400)))
        ;; Both gates pass -> 200
        (let-values (((ok c r) (evaluate-adapter-oom-rss-admission
                                 256 4096 rss-limit-pct: 75 sample: ok-host
                                 rss-bytes: (* 2 +gib+) host-total-bytes: tot32)))
          (check (list ok c) => '(#t 200))
          (check (hash-get r "admitted") => #t)
          (check (hash-get r "host_ram_admitted") => #t)
          (check (hash-get r "rss_budget_admitted") => #t))
        ;; Host RAM plentiful (16 GiB) BUT self-process RSS would exceed 75% (24 GiB) -> 503!
        (let-values (((ok c r) (evaluate-adapter-oom-rss-admission
                                 256 4096 rss-limit-pct: 75 sample: ok-host
                                 rss-bytes: (- (* 24 +gib+) (* 64 1048576))
                                 host-total-bytes: tot32)))
          (check (list ok c) => '(#f 503))
          (check (hash-get r "host_ram_admitted") => #t)
          (check (hash-get r "rss_budget_admitted") => #f)
          (check (hash-get r "error") => "process-rss-budget-exceeded"))
        ;; Zero host total RAM -> fail-closed 503
        (let-values (((ok c r) (evaluate-adapter-oom-rss-admission
                                 64 1024 sample: ok-host rss-bytes: 1048576 host-total-bytes: 0)))
          (check (list ok c) => '(#f 503))
          (check (hash-get r "error") => "host-total-ram-unavailable"))
        ;; Critical VM pressure opens circuit even with huge RSS headroom -> 503
        (let-values (((ok c r) (evaluate-adapter-oom-rss-admission
                                 64 1024 sample: crit-h rss-bytes: (* 1 +gib+) host-total-bytes: tot32)))
          (check (list ok c) => '(#f 503))
          (check (hash-get r "error") => "os-pressure-critical-circuit-open"))
        ;; Low live available RAM -> 503
        (let-values (((ok c r) (evaluate-adapter-oom-rss-admission
                                 512 2048 sample: low-h rss-bytes: (* 1 +gib+) host-total-bytes: tot32)))
          (check (list ok c) => '(#f 503))
          (check (hash-get r "error") => "insufficient-live-available-ram"))
        ;; Live end-to-end admission agrees with live host sample
        (let-values (((lok lcode lrep) (evaluate-adapter-oom-rss-admission 1 64 rss-limit-pct: 90)))
          (check (boolean? lok) => #t)
          (check (or (= lcode 200) (= lcode 503)) => #t)
          (check (hash-get lrep "admitted") => lok))))

    (test-case "2. REQ-IDWR-58 Darwin pressure-adaptive zero-copy MoE mode & SRFI-226 handler"
      (let ((nom-s  (hash ("avail_ram_bytes" (* 12 +gib+)) ("emmu_pressure" 0)))
            (crit-s (hash ("avail_ram_bytes" (* 12 +gib+)) ("emmu_pressure" 2)))
            (low-s  (hash ("avail_ram_bytes" (* 4 +gib+))  ("emmu_pressure" 0))))
        ;; Invalid parameters -> 400
        (let-values (((o0 c0 _r0) (select-zerocopy-moe-pressure-mode min-headroom-mib: 0 sample: nom-s))
                     ((o1 c1 _r1) (select-zerocopy-moe-pressure-mode force-mode: 3 sample: nom-s))
                     ((o2 c2 _r2) (select-zerocopy-moe-pressure-mode cur-mode: 5 sample: nom-s)))
          (check (list o0 c0 o1 c1 o2 c2) => '(#f 400 #f 400 #f 400)))
        ;; Nominal -> Mode 1 (full-file 1-CB), initial open requires no unload
        (let-values (((ok c r) (select-zerocopy-moe-pressure-mode cur-mode: -1 sample: nom-s)))
          (check (list ok c) => '(#t 200))
          (check (hash-get r "chosen_mode") => +zc-mode-full-file-1cb+)
          (check (hash-get r "chosen_mode_label") => 'zc-full-file-1cb)
          (check (hash-get r "darwin_throttle") => #f)
          (check (hash-get r "unload_before_load_required") => #f)
          (check (hash-get r "max_active_big_executors") => 1))
        ;; Critical pressure while on Mode 1 -> Mode 2 (async micro ring) + strict unload-before-load
        (let-values (((ok c r) (select-zerocopy-moe-pressure-mode cur-mode: 1 sample: crit-s)))
          (check (list ok c) => '(#t 200))
          (check (hash-get r "chosen_mode") => +zc-mode-async-micro-ring+)
          (check (hash-get r "darwin_throttle") => #t)
          (check (hash-get r "release_pages") => #t)
          (check (hash-get r "unload_before_load_required") => #t)
          (check (hash-get r "max_active_big_executors") => 1))
        ;; Low headroom (< 6144 MiB) -> Mode 2
        (let-values (((ok c r) (select-zerocopy-moe-pressure-mode cur-mode: 1 sample: low-s)))
          (check (list ok c) => '(#t 200))
          (check (hash-get r "chosen_mode") => +zc-mode-async-micro-ring+)
          (check (hash-get r "unload_before_load_required") => #t))
        ;; Explicit force-mode 0 -> Mode 0 ('zc-micro-stream)
        (let-values (((ok c r) (select-zerocopy-moe-pressure-mode cur-mode: 2 force-mode: 0 sample: crit-s)))
          (check (list ok c) => '(#t 200))
          (check (hash-get r "chosen_mode") => +zc-mode-micro-stream+)
          (check (hash-get r "forced") => #t)
          (check (hash-get r "unload_before_load_required") => #t))
        ;; SRFI-226 algebraic effect handler dispatch
        (let ((res (with-oopp-effect-policy
                     (list (make-zerocopy-moe-pressure-effect-handler sample-src: crit-s))
                     (lambda () (perform! +emmu-effect-select-zerocopy-mode+ (list 1 6144))))))
          (check (hash-get res "ok") => #t)
          (check (hash-get res "chosen_mode") => 2)
          (check (hash-get res "unload_before_load_required") => #t))))

    (test-case "3. ADR-0108 policy-sealed 8Q SMMLA tree GQA: u32 collision 403, RT-1 422, 1W == 4W 0-ULP"
      (let* ((B 8) (nq 8) (nkv 2) (nb 16) (bt 16) (hd 64)
             (q-sz   (fx* B (fx* nq hd)))
             (m-sz   (fx* nkv nb))
             (tok-sz (fx* m-sz bt))
             (kv8-sz (fx* tok-sz hd))
             (kv4-sz (fx* tok-sz (fxarithmetic-shift-right hd 1)))
             (q      (%synth-f32 q-sz 11 0.18))
             (kmin   (make-u16vector (fx* m-sz hd) +fp16-neg-small+))
             (kmax   (make-u16vector (fx* m-sz hd) +fp16-pos-small+))
             (bdom   (make-u32vector m-sz 42))
             (bseq   (make-u32vector m-sz 4))
             (btier  (make-emmu-mixed-kv-tier-table nkv nb 2 2))
             (ks32   (%synth-f32 kv8-sz 29 0.12))
             (vs32   (%synth-f32 kv8-sz 53 0.22))
             (k8     (make-u8vector kv8-sz 0)) (v8 (make-u8vector kv8-sz 0))
             (k8s    (make-f32vector tok-sz 0.0)) (v8s (make-f32vector tok-sz 0.0))
             (k4     (make-u8vector kv4-sz 0)) (v4 (make-u8vector kv4-sz 0))
             (k4s    (make-f32vector tok-sz 0.0)) (v4s (make-f32vector tok-sz 0.0))
             (o1     (make-f32vector q-sz 3.25))
             (o4     (make-f32vector q-sz 3.25))
             (o-sent (%f32-copy o1))
             (ko1    (make-u32vector nq 0))
             (ko4    (make-u32vector nq 0))
             (pool   (create-worker-slab-pool 4))
             (hi42   (+ #x100000000 42))
             (doms-ok  (make-vector B hi42))
             (doms-col (make-vector B hi42))
             (seals-ok (make-vector B "ps-tree-gqa-v1"))
             (seals-bd (make-vector B "ps-tree-gqa-v1")))
        (quantize-emmu-int8-kv-slab! ks32 tok-sz hd k8 k8s)
        (quantize-emmu-int8-kv-slab! vs32 tok-sz hd v8 v8s)
        (quantize-emmu-q4-kv-slab! ks32 tok-sz hd k4 k4s)
        (quantize-emmu-q4-kv-slab! vs32 tok-sz hd v4 v4s)
        ;; Mark 2 interior blocks hot via wide FP16 bounds
        (for-each
          (lambda (blk)
            (let kh-lp ((kh 0))
              (when (fx< kh nkv)
                (let ((off (fx* (fx+ (fx* kh nb) blk) hd)))
                  (let ilp ((i 0))
                    (when (fx< i hd)
                      (u16vector-set! kmin (fx+ off i) +fp16-neg-half+)
                      (u16vector-set! kmax (fx+ off i) +fp16-pos-half+)
                      (ilp (fx+ i 1)))))
                (kh-lp (fx+ kh 1)))))
          '(4 10))
        ;; Inject u32-colliding tenant at slot 3 (42 vs 2^32 + 42)!
        (vector-set! doms-col 3 42)
        (let-values (((ok c r) (execute-policy-sealed-batched-tree-8q-gqa!
                                 B nq nkv nb bt hd 2 2 0.25
                                 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s
                                 o1 ko1 pool doms-col seals-ok hi42 "ps-tree-gqa-v1")))
          (check (list ok c) => '(#f 403))
          (check (hash-get r "rejected_index") => 3)
          (check (hash-get r "u32_domain_collided") => #t)
          (check (hash-get r "kernel_calls") => 0)
          (check (%f32-exact-eq? o1 o-sent) => #t))
        ;; Policy seal drift at slot 2 -> 403, u32_domain_collided=#f, 0-ULP
        (vector-set! seals-bd 2 "ps-tree-gqa-evil")
        (let-values (((ok c r) (execute-policy-sealed-batched-tree-8q-gqa!
                                 B nq nkv nb bt hd 2 2 0.25
                                 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s
                                 o1 ko1 pool doms-ok seals-bd hi42 "ps-tree-gqa-v1")))
          (check (list ok c) => '(#f 403))
          (check (hash-get r "rejected_index") => 2)
          (check (hash-get r "u32_domain_collided") => #f)
          (check (%f32-exact-eq? o1 o-sent) => #t))
        ;; RT-1: Sink block 0 downgraded to Q4_WARM -> 422, 0-ULP
        (u8vector-set! btier 0 +emmu-kv-tier-q4-warm+)
        (let-values (((ok c r) (execute-policy-sealed-batched-tree-8q-gqa!
                                 B nq nkv nb bt hd 2 2 0.25
                                 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s
                                 o1 ko1 pool doms-ok seals-ok hi42 "ps-tree-gqa-v1")))
          (check (list ok c) => '(#f 422))
          (check (hash-get r "bad_kv_head") => 0)
          (check (hash-get r "bad_block") => 0)
          (check (%f32-exact-eq? o1 o-sent) => #t))
        (u8vector-set! btier 0 +emmu-kv-tier-q8-hot+)
        ;; RT-1: Local tail block nb-1 downgraded on KV head 1 -> 422
        (u8vector-set! btier (fx+ nb (fx- nb 1)) +emmu-kv-tier-q4-warm+)
        (let-values (((ok c r) (execute-policy-sealed-batched-tree-8q-gqa!
                                 B nq nkv nb bt hd 2 2 0.25
                                 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s
                                 o1 ko1 pool doms-ok seals-ok hi42 "ps-tree-gqa-v1")))
          (check (list ok c) => '(#f 422))
          (check (hash-get r "bad_kv_head") => 1)
          (check (hash-get r "bad_block") => (fx- nb 1)))
        (u8vector-set! btier (fx+ nb (fx- nb 1)) +emmu-kv-tier-q8-hot+)
        ;; commit?: #f readonly abort -> 200, 0 calls, 0-ULP
        (let-values (((ok c r) (execute-policy-sealed-batched-tree-8q-gqa!
                                 B nq nkv nb bt hd 2 2 0.25
                                 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s
                                 o1 ko1 pool doms-ok seals-ok hi42 "ps-tree-gqa-v1" commit?: #f)))
          (check (list ok c) => '(#t 200))
          (check (hash-get r "status") => 'readonly-aborted)
          (check (hash-get r "kernel_calls") => 0)
          (check (%f32-exact-eq? o1 o-sent) => #t))
        ;; Real hardware 8Q SMMLA execution: 1W == 4W 0-ULP bit-exact!
        (when (emmu-has-batched-tree-8q-smmla?)
          (let-values (((ok1 c1 r1) (execute-policy-sealed-batched-tree-8q-gqa!
                                      B nq nkv nb bt hd 2 2 0.25
                                      q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s
                                      o1 ko1 pool doms-ok seals-ok hi42 "ps-tree-gqa-v1"
                                      desired-workers: 1))
                       ((ok4 c4 r4) (execute-policy-sealed-batched-tree-8q-gqa!
                                      B nq nkv nb bt hd 2 2 0.25
                                      q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s
                                      o4 ko4 pool doms-ok seals-ok hi42 "ps-tree-gqa-v1"
                                      desired-workers: 4)))
            (check (list ok1 c1 ok4 c4) => '(#t 200 #t 200))
            (check (hash-get r1 "c11_domain_u32") => 42)
            (check (hash-get r4 "out_mutated") => #t)
            (check (%f32-exact-eq? o1 o4) => #t)
            (check (%f32-exact-eq? o1 o-sent) => #f)))))

    (test-case "4. ADR-0108 policy-sealed batched Q8_0 GDN + ATTN-2: u32 collision 403 & 1W == 4W 0-ULP"
      (let* ((B-req 4) (nh 8) (K 8) (dk 64) (dv 64)
             (pars  (u32vector 0 0 1 1 2 0 5 6))
             (topo  (make-spec-tree-topology-from-parents pars))
             (bh    (fx* B-req nh))
             (s-sz  (fx* bh (fx* dv dk)))
             (sc-sz (fx* bh dv))
             (q-sz  (fx* bh (fx* K dk)))
             (v-sz  (fx* bh (fx* K dv)))
             (ab-sz (fx* bh K))
             (sf32  (%synth-f32 s-sz 7 0.05))
             (si8   (make-u8vector s-sz 0))
             (ssc   (make-f32vector sc-sz 0.0))
             (q     (%synth-f32 q-sz 13 0.08))
             (k     (%synth-f32 q-sz 17 0.07))
             (v     (%synth-f32 v-sz 23 0.12))
             (al    (make-f32vector ab-sz 0.90))
             (be    (make-f32vector ab-sz 0.25))
             (o1    (make-f32vector v-sz -1.5))
             (o4    (make-f32vector v-sz -1.5))
             (osent (%f32-copy o1))
             (pool  (create-worker-slab-pool 4))
             (hi55  (+ #x200000000 55))
             (d-ok  (make-vector B-req hi55))
             (d-col (make-vector B-req hi55))
             (s-ok  (make-vector B-req "ps-gdn-batch-v1")))
        (quantize-emmu-gdn-q8-state! sf32 bh dv dk si8 ssc)
        (vector-set! d-col 2 55)
        ;; u32 collision on request 2 -> 403, 0-ULP
        (let-values (((ok c r) (execute-policy-sealed-batched-tree-gdn!
                                 B-req nh K dk dv topo si8 ssc q k v al be o1 pool
                                 d-col s-ok hi55 "ps-gdn-batch-v1")))
          (check (list ok c) => '(#f 403))
          (check (hash-get r "rejected_index") => 2)
          (check (hash-get r "u32_domain_collided") => #t)
          (check (%f32-exact-eq? o1 osent) => #t))
        ;; Topology K mismatch -> 400
        (let-values (((ok c _r) (execute-policy-sealed-batched-tree-gdn!
                                  B-req nh 4 dk dv topo si8 ssc q k v al be o1 pool
                                  d-ok s-ok hi55 "ps-gdn-batch-v1")))
          (check (list ok c) => '(#f 400)))
        ;; Readonly abort verifies ATTN-2 DFS-interval equivalence (0 mask bytes) with 0-ULP!
        (let-values (((ok c r) (execute-policy-sealed-batched-tree-gdn!
                                 B-req nh K dk dv topo si8 ssc q k v al be o1 pool
                                 d-ok s-ok hi55 "ps-gdn-batch-v1"
                                 verify-attn2?: #t commit?: #f)))
          (check (list ok c) => '(#t 200))
          (check (hash-get (hash-get r "attn2_equiv") "ok") => #t)
          (check (hash-get (hash-get r "attn2_equiv") "mask_matrix_bytes") => 0)
          (check (%f32-exact-eq? o1 osent) => #t))
        ;; Real hardware 1W == 4W bit-exact 0-ULP parity
        (when (emmu-has-batched-tree-8q-smmla?)
          (let-values (((ok1 c1 r1) (execute-policy-sealed-batched-tree-gdn!
                                      B-req nh K dk dv topo si8 ssc q k v al be o1 pool
                                      d-ok s-ok hi55 "ps-gdn-batch-v1" desired-workers: 1))
                       ((ok4 c4 _r4) (execute-policy-sealed-batched-tree-gdn!
                                       B-req nh K dk dv topo si8 ssc q k v al be o4 pool
                                       d-ok s-ok hi55 "ps-gdn-batch-v1" desired-workers: 4)))
            (check (list ok1 c1 ok4 c4) => '(#t 200 #t 200))
            (check (hash-get r1 "c11_domain_u32") => 55)
            (check (%f32-exact-eq? o1 o4) => #t)
            (check (%f32-exact-eq? o1 osent) => #f)))))

    (test-case "5. REQ-EMMU-62..63 epistemic Shared-Only bypass (K=0), Audit-0ULP & ExFold-2"
      (let ((surps '(0 100 200 1999 2000 8000))
            (pmask '(#t #t #f #f #f #f))
            (cands '((1 10 1 0 8 120)    ;; valid -> fold #1 into expert 10
                     (2 10 2 0 8 300)    ;; valid -> fold #2 into expert 10 (hits max-fanin=2)
                     (3 10 1 0 8 100)    ;; rejected: fanin=2 >= max-fanin=2
                     (4 11 1 1 9 100)    ;; rejected: protected token in source (src-prot=1)
                     (10 10 1 0 8 50)    ;; rejected: self-fold
                     (5 11 1 0 9 500)    ;; rejected: loss=500 >= tau=500
                     (6 12 1 0 4 100)))  ;; rejected: dst-count=4 < min-hot=6
            (hi99 (+ #x100000000 99)))
        ;; u32 collision -> 403
        (let-values (((ok c r) (plan-policy-sealed-epistemic-bypass-wave
                                 surps pmask 99 "ps-ep" hi99 "ps-ep")))
          (check (list ok c) => '(#f 403))
          (check (hash-get r "u32_domain_collided") => #t))
        ;; Invalid lengths / policy bounds -> 400
        (let-values (((o0 c0 _r0) (plan-policy-sealed-epistemic-bypass-wave '(100) '() 99 "ps" 99 "ps"))
                     ((o1 c1 _r1) (plan-policy-sealed-epistemic-bypass-wave
                                    surps pmask 99 "ps" 99 "ps"
                                    policy: (.cc OoppEpistemicBypassPolicy. k-max: 0)))
                     ((o2 c2 _r2) (plan-policy-sealed-epistemic-bypass-wave
                                    surps pmask 99 "ps" 99 "ps" max-fanin: 9)))
          (check (list o0 c0 o1 c1 o2 c2) => '(#f 400 #f 400 #f 400)))
        ;; Standard mode: spine immune, 2 low-surprisal bypasses, 2 fanin-bounded ExFold-2 folds
        (let-values (((ok c r) (plan-policy-sealed-epistemic-bypass-wave
                                 surps pmask hi99 "ps-ep" hi99 "ps-ep"
                                 cold-candidates: cands n-experts: 64
                                 cold-tail-max: 2 min-hot-tokens: 6 tau-fold-bps: 500 max-fanin: 2)))
          (check (list ok c) => '(#t 200))
          (check (hash-get r "token_k_plan") => '(2 2 0 0 2 2))
          (check (hash-get r "bypassed_count") => 2)
          (check (hash-get r "spine_bypassed_count") => 0)
          (check (hash-get r "spine_immune") => #t)
          (check (hash-get r "folded_count") => 2)
          (check (hash-get r "rejected_fold_count") => 5)
          (check (hash-get r "max_fanin_used") => 2)
          (check (hash-get r "saved_sparse_pairs") => 40)
          (check (>= (hash-get r "adaptive_survival_bps") 1500) => #t))
        ;; Audit-0ULP override: globally disables BOTH bypass & ExFold-2!
        (let-values (((ok c r) (plan-policy-sealed-epistemic-bypass-wave
                                 surps pmask hi99 "ps-ep" hi99 "ps-ep"
                                 audit-0ulp?: #t cold-candidates: cands
                                 n-experts: 64 cold-tail-max: 2 min-hot-tokens: 6
                                 tau-fold-bps: 500 max-fanin: 2)))
          (check (list ok c) => '(#t 200))
          (check (hash-get r "audit_0ulp") => #t)
          (check (hash-get r "effective_bypass_tau") => 0)
          (check (hash-get r "effective_fold_tau") => 0)
          (check (hash-get r "bypassed_count") => 0)
          (check (hash-get r "folded_count") => 0)
          (check (hash-get r "spine_bypassed_count") => 0)
          (check (hash-get r "token_k_plan") => '(2 2 2 2 2 2)))
        ;; Monotone 8-octant adaptive survival across full [0, 10000] range
        (let* ((pts '(0 1250 2500 3750 5000 6250 7500 8750 10000))
               (vals (map (lambda (s) (compute-adaptive-survival-bps s OoppEpistemicBypassPolicy.)) pts)))
          (let lp ((xs vals))
            (when (and (pair? xs) (pair? (cdr xs)))
              (check (<= (car xs) (cadr xs)) => #t)
              (check (>= (car xs) 1500) => #t)
              (lp (cdr xs)))))))

    (test-case "6. Dual-LoRA post-KV residual overlay (real Metal GPU) & tamper-immune snapshot cache"
      ;; Part A: Per-micro-batch post-KV low-rank LoRA residuals over identical shared backbone x0==x1
      (let* ((nl 4) (B-mb 4) (M-ffn 32) (K-dim 32) (rank 4) (slices 2)
             (sched (make-periodic-hybrid-layer-schedule nl 3))
             (rdom  (make-u32vector (fx* B-mb 2) 77))
             (plan  (compile-emmu-hybrid-layer-graph-plan sched (fx* B-mb 2) B-mb 77 rdom 4 4 slices))
             (pool  (create-worker-slab-pool slices))
             (wg    (%synth-f32 (fx* M-ffn K-dim) 601 0.04))
             (wu    (%synth-f32 (fx* M-ffn K-dim) 602 0.04))
             (x-sh  (%synth-f32 (fx* B-mb K-dim) 603 0.25))
             (o0    (make-f32vector (fx* B-mb M-ffn) 1.75))
             (o1    (make-f32vector (fx* B-mb M-ffn) 1.75))
             (ob    (make-f32vector (fx* B-mb M-ffn) 0.0))
             (ob1   (make-f32vector (fx* B-mb M-ffn) 0.0))
             (osent (%f32-copy o0))
             (noop  (lambda (_l _m _s) (void)))
             (hi77  (+ #x100000000 77))
             (a-act (%synth-f32 (fx* rank K-dim) 701 0.30))
             (b-act (%synth-f32 (fx* M-ffn rank) 702 0.35))
             (a-ref (%synth-f32 (fx* rank K-dim) 703 -0.25))
             (b-ref (%synth-f32 (fx* M-ffn rank) 704 0.40))
             (d-act (make-delta-stratum "rlvr-actor" 'rlvr-policy-diff rank K-dim M-ffn
                                        scale-f32: 0.75 domain-tag: 77 a-f32: a-act b-f32: b-act))
             (d-ref (make-delta-stratum "rlvr-ref" 'rlvr-policy-diff rank K-dim M-ffn
                                        scale-f32: 0.50 domain-tag: 77 a-f32: a-ref b-f32: b-ref))
             (d-zero (make-delta-stratum "rlvr-zero" 'rlvr-policy-diff rank K-dim M-ffn
                                         scale-f32: 0.0 domain-tag: 77 a-f32: a-act b-f32: b-act))
             (d-evil (make-delta-stratum "evil-col" 'rlvr-policy-diff rank K-dim M-ffn
                                         scale-f32: 1.0 domain-tag: hi77 a-f32: a-act b-f32: b-act))
             (d-shp  (make-delta-stratum "bad-shape" 'rlvr-policy-diff rank K-dim 16
                                         scale-f32: 1.0 domain-tag: 77 a-f32: a-act b-f32: b-act)))
        ;; Cross-tenant u32-colliding delta -> 403 pre-GPU, 0-ULP!
        (let-values (((ok c r) (execute-hetero-dual-lora-uma-pingpong!
                                 plan pool noop noop x-sh x-sh o0 o1 B-mb M-ffn K-dim
                                 +emmu-mtl-act-silu+ 77 "ps-act" 77 "ps-ref"
                                 77 "ps-act" "ps-ref" emmu-slices: slices
                                 mb0-deltas: (list d-act) mb1-deltas: (list d-evil))))
          (check (list ok c) => '(#f 403))
          (check (hash-get r "rejected_microbatch") => 1)
          (check (hash-get r "u32_domain_collided") => #t)
          (check (hash-get r "gpu_ffn_calls") => 0)
          (check (%f32-exact-eq? o0 osent) => #t))
        ;; Shape mismatch delta -> 400 pre-GPU, 0-ULP!
        (let-values (((ok c r) (execute-hetero-dual-lora-uma-pingpong!
                                 plan pool noop noop x-sh x-sh o0 o1 B-mb M-ffn K-dim
                                 +emmu-mtl-act-silu+ 77 "ps-act" 77 "ps-ref"
                                 77 "ps-act" "ps-ref" emmu-slices: slices
                                 mb0-deltas: (list d-shp))))
          (check (list ok c) => '(#f 400))
          (check (hash-get r "gpu_ffn_calls") => 0)
          (check (%f32-exact-eq? o0 osent) => #t))
        ;; commit?: #f dry-run -> 200, lora_residuals_applied=#f, 0-ULP!
        (let-values (((ok c r) (execute-hetero-dual-lora-uma-pingpong!
                                 plan pool noop noop x-sh x-sh o0 o1 B-mb M-ffn K-dim
                                 +emmu-mtl-act-silu+ 77 "ps-act" 77 "ps-ref"
                                 77 "ps-act" "ps-ref" emmu-slices: slices
                                 mb0-deltas: (list d-act) mb1-deltas: (list d-ref)
                                 commit?: #f)))
          (check (list ok c) => '(#t 200))
          (check (hash-get r "lora_residuals_applied") => #f)
          (check (hash-get r "mb0_delta_count") => 1)
          (check (%f32-exact-eq? o0 osent) => #t))
        ;; Real Metal GPU: zero-scale 0-ULP parity, then distinct actor vs C4-deduped ref residuals!
        (when (emmu-metal-async-ffn-available?)
          (init-emmu-metal-async-ffn-pool! B-mb M-ffn K-dim wg wu)
          (let-values (((ok0 c0 _r0) (execute-hetero-dual-lora-uma-pingpong!
                                       plan pool noop noop x-sh x-sh ob ob1 B-mb M-ffn K-dim
                                       +emmu-mtl-act-silu+ 77 "ps-base" 77 "ps-zero"
                                       77 "ps-base" "ps-zero" emmu-slices: slices
                                       mb0-deltas: '() mb1-deltas: (list d-zero))))
            (check (list ok0 c0) => '(#t 200))
            (check (%f32-exact-eq? ob ob1) => #t))
          ;; Pass d-ref TWICE to verify C4 diamond deduplication applies it exactly ONCE!
          (let-values (((ok1 c1 r1) (execute-hetero-dual-lora-uma-pingpong!
                                      plan pool noop noop x-sh x-sh o0 o1 B-mb M-ffn K-dim
                                      +emmu-mtl-act-silu+ 77 "ps-act" 77 "ps-ref"
                                      77 "ps-act" "ps-ref" emmu-slices: slices
                                      mb0-deltas: (list d-act) mb1-deltas: (list d-ref d-ref))))
            (check (list ok1 c1) => '(#t 200))
            (check (hash-get r1 "lora_residuals_applied") => #t)
            (check (%f32-exact-eq? o0 o1) => #f)
            (let ((max-e0 0.0) (max-e1 0.0))
              (let rlp ((row 0))
                (when (fx< row B-mb)
                  (let clp ((col 0))
                    (when (fx< col M-ffn)
                      (let* ((idx (fx+ (fx* row M-ffn) col))
                             (bval (f32vector-ref ob idx))
                             (e0 (flabs (fl- (fl- (f32vector-ref o0 idx) bval)
                                             (%ref-lora-delta-row a-act b-act 0.75 rank K-dim M-ffn x-sh row col))))
                             (e1 (flabs (fl- (fl- (f32vector-ref o1 idx) bval)
                                             (%ref-lora-delta-row a-ref b-ref 0.50 rank K-dim M-ffn x-sh row col)))))
                        (when (fl> e0 max-e0) (set! max-e0 e0))
                        (when (fl> e1 max-e1) (set! max-e1 e1)))
                      (clp (fx+ col 1))))
                  (rlp (fx+ row 1))))
              (check (fl< max-e0 1.0e-5) => #t)
              (check (fl< max-e1 1.0e-5) => #t)))))

      ;; Part B: Raw-content FNV-64 tamper-immune snapshot audit cache (FIFO-bounded)
      (let* ((tmp   (%make-tmp-dir "kont-p71-cache"))
             (f-a   (path-expand "a.json" tmp))
             (f-b   (path-expand "b.json" tmp))
             (f-c   (path-expand "c.json" tmp))
             (cp    (make-delta-strata-control-plane 80000 #t))
             (tl-a  (make-policy-bound-timeline))
             (tl-b  (make-policy-bound-timeline))
             (cache (make-snapshot-audit-cache max-entries: 2)))
        (unwind-protect
          (begin
            (create-directory tmp)
            (.call tl-a .record-turn! "s1" 16 "qwen" 101 cp)
            (.call tl-a .record-turn! "s1" 32 "qwen" 101 cp)
            (.call tl-a .save-disk! f-a)
            (.call tl-b .record-turn! "s1" 16 "qwen" 101 cp)
            (.call tl-b .record-turn! "s1" 99 "qwen" 101 cp)
            (.call tl-b .save-disk! f-b)
            (.call tl-a .record-turn! "s1" 48 "qwen" 101 cp)
            (.call tl-a .save-disk! f-c)
            ;; 1st diff: cold cache misses (2 entries inserted)
            (let-values (((ok c r) (diff-policy-timeline-snapshots f-a f-b audit-cache: cache)))
              (check (list ok c) => '(#t 200))
              (check (hash-get r "cache_hit_left") => #f)
              (check (hash-get r "cache_hit_right") => #f)
              (check (hash-get r "diff_count") => 1))
            ;; 2nd diff: both hit!
            (let-values (((ok c r) (diff-policy-timeline-snapshots f-a f-b audit-cache: cache)))
              (check (list ok c) => '(#t 200))
              (check (hash-get r "cache_hit_left") => #t)
              (check (hash-get r "cache_hit_right") => #t))
            ;; HTTP route with audit-cache: hits both sides!
            (let-values (((hc _ct hbody)
                          (dispatch-policy-incremental-proof-route
                            tl-a "POST" "/v1/timelines/diff-snapshots"
                            (tl-to-json (hash ("left_path" f-a) ("right_path" f-b)))
                            audit-cache: cache)))
              (check hc => 200)
              (let ((hj (tl-parse-json hbody)))
                (check (hash-get hj "cache_hit_left") => #t)
                (check (hash-get hj "cache_hit_right") => #t)))
            ;; Adversarial 1-byte body tamper on f-a keeping JSON outer_fnv64_seal untouched!
            (let* ((orig (read-file-string f-a))
                   (tampered (%replace-first-substr orig ":32" ":33")))
              (call-with-output-file f-a (lambda (p) (display tampered p))))
            (let-values (((ok c _r) (diff-policy-timeline-snapshots f-a f-b audit-cache: cache)))
              (check (list ok c) => '(#f 422)))
            ;; Insert f-c -> FIFO eviction preserves entries <= 2
            (let-values (((ok c _r) (diff-policy-timeline-snapshots f-b f-c audit-cache: cache)))
              (check (list ok c) => '(#t 200)))
            (let ((st (snapshot-audit-cache-stats cache)))
              (check (<= (hash-get st "entries") 2) => #t)
              (check (>= (hash-get st "evictions") 1) => #t)
              (check (>= (hash-get st "hits") 5) => #t))
            (snapshot-audit-cache-clear! cache)
            (check (hash-get (snapshot-audit-cache-stats cache) "entries") => 0))
          (%rm-rf-dir tmp)))
      (displayln "PHASE71_E2E_OK metal_async_ffn_available=" (emmu-metal-async-ffn-available?)
                 " batched_tree_8q_smmla=" (emmu-has-batched-tree-8q-smmla?)))))
