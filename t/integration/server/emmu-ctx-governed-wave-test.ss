;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Hardware E2E, Red-Team & 8x Actor-Fanout Stress Suite
;;; for ADR-0116 (Context-Governed Active-Shared & Spine-Pure Mega-Wave Engine
;;; x Live Native Mach UMA Pressure Sensor x Unified Island-2 Serving Closure).

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime
        :tao3k/kontinuum/runtime/emmu-kv/ctx-governed-wave
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving)

(export emmu-ctx-governed-wave-test)

(def (mk-live-inputs n-reqs seq-len hdim)
  (let* ((b-log (* n-reqs seq-len))
         (x     (make-f32vector (* b-log hdim) 0.0))
         (toks  (make-u32vector b-log 0))
         (doms  (make-u32vector n-reqs 7))
         (seals (make-u64vector n-reqs 9001))
         (sw    (quotient (+ b-log 31) 32))
         (spine (make-u32vector sw 0))
         (surp  (make-f32vector b-log 0.15)))
    ;; Mark first 4 tokens of each request as protected Spine tokens
    (let lp-r ((r 0))
      (when (< r n-reqs)
        (let ((base (* r seq-len)))
          (let lp-t ((t 0))
            (when (< t seq-len)
              (let ((idx (+ base t)))
                (u32vector-set! toks idx (if (< t 16) (+ 100 t) (+ 1000 idx)))
                (when (< t 4)
                  (let ((w (quotient idx 32))
                        (bit (bitwise-and idx 31)))
                    (u32vector-set! spine w (bitwise-ior (u32vector-ref spine w)
                                                         (arithmetic-shift 1 bit)))
                    (f32vector-set! surp idx 0.92)))
                (let lp-d ((d 0))
                  (when (< d hdim)
                    (f32vector-set! x (+ (* idx hdim) d)
                                    (* 0.005 (exact->inexact (+ 1 (modulo (+ idx d) 17)))))
                    (lp-d (+ d 1)))))
              (lp-t (+ t 1)))))
        (lp-r (+ r 1))))
    (values x toks doms seals spine surp)))

(def emmu-ctx-governed-wave-test
  (test-suite "ADR-0116 Context-Governed Active-Shared & Spine-Pure Mega-Wave + Live Mach UMA + Island-2 Closure"

    (test-case "1. Live native Mach VM UMA headroom probe & fixnum capability mask"
      (let ((caps (ctx-governed-wave-caps))
            (uma  (probe-uma-headroom)))
        (check (fixnum? caps) => #t)
        (check (= caps +cgw-cap-all+) => #t)
        (check (emmu-has-ctx-governed-wave?) => #t)
        (check (cdr (assq 'ok? uma)) => #t)
        (check (> (cdr (assq 'total-ram-mib uma)) 0) => #t)
        (check (> (cdr (assq 'live-avail-mib uma)) 0) => #t)
        (check (<= (cdr (assq 'os-pressure-level uma)) 2) => #t)))

    (test-case "2. Pure policy invariants: Desktop Smoothness #1, Audit-Exact, Compact-Act, Surprisal Lift & k_min monotonicity"
      (let ((pol (make-ctx-governed-wave-policy
                   zero-penalty-ctx-tokens: 32768
                   hard-ceiling-ctx-tokens: 131072
                   min-live-avail-mib: 4096
                   min-router-mass-bps: 7500
                   min-dn-energy-mass-bps: 7500
                   enable-active-shared?: #t
                   enable-spine-pure?: #t
                   req-k-min: 2)))
        ;; Strict tenant seal
        (check (valid-tenant-domain? 0) => #f)
        (check (valid-tenant-domain? -1) => #f)
        (check (valid-tenant-domain? 4294967296) => #f)
        (check (valid-tenant-domain? 1) => #t)
        (check (valid-tenant-domain? 4294967295) => #t)

        ;; Desktop Smoothness #1: OS pressure > 0 -> fail-closed host fallback
        (let* ((pp (plan-ctx-governed-wave pol 7 8 512 98304 1000 16384 1))
               (dp (select-governed-ema-dispatch (cdr (assq 'admit-accel-wave? pp)) 3500 3200 1200 #f)))
          (check (cdr (assq 'admit-accel-wave? pp)) => #f)
          (check (cdr (assq 'exec-regime pp)) => +cgw-regime-efficiency-host+)
          (check (cdr (assq 'use-active-shared? pp)) => #f)
          (check (cdr (assq 'use-spine-pure? pp)) => #f)
          (check (cdr (assq 'eff-router-mass-bps pp)) => 10000)
          (check (cdr (assq 'eff-k-min pp)) => 8)
          (check (cdr (assq 'use-blk-sparse-dn? pp)) => #f)
          (check (cdr (assq 'dispatch-mode dp)) => 'inline)
          (check (cdr (assq 'forced-inline-by-pressure? dp)) => #t))

        ;; High-context nominal pyramid acceleration activates all levers
        (let ((np (plan-ctx-governed-wave pol 7 8 512 98304 1000 16384 0)))
          (check (cdr (assq 'admit-accel-wave? np)) => #t)
          (check (cdr (assq 'exec-regime np)) => +cgw-regime-pyramid-accel+)
          (check (cdr (assq 'use-active-shared? np)) => #t)
          (check (cdr (assq 'use-spine-pure? np)) => #t)
          (check (< (cdr (assq 'eff-router-mass-bps np)) 10000) => #t)
          (check (< (cdr (assq 'eff-k-min np)) 8) => #t)
          (check (cdr (assq 'use-blk-sparse-dn? np)) => #t)
          (check (>= (cdr (assq 'active-lever-count np)) 15) => #t))

        ;; Surprisal lift immunity restores lossless retention, router mass, k_min, and DN mass
        (let ((sp (plan-ctx-governed-wave pol 7 8 512 98304 9000 16384 0)))
          (check (cdr (assq 'retention-bps sp)) => 10000)
          (check (cdr (assq 'eff-router-mass-bps sp)) => 10000)
          (check (cdr (assq 'eff-k-min sp)) => 8)
          (check (cdr (assq 'eff-dn-mass-bps sp)) => 10000)
          (check (cdr (assq 'use-blk-sparse-dn? sp)) => #f))

        ;; Audit-Exact total closure
        (let* ((apol (make-ctx-governed-wave-policy audit-exact?: #t))
               (ap   (plan-ctx-governed-wave apol 7 8 512 98304 500 16384 0)))
          (check (cdr (assq 'retention-bps ap)) => 10000)
          (check (cdr (assq 'use-active-shared? ap)) => #f)
          (check (cdr (assq 'eff-router-mass-bps ap)) => 10000)
          (check (cdr (assq 'eff-k-min ap)) => 8)
          (check (cdr (assq 'eff-dn-mass-bps ap)) => 10000)
          (check (cdr (assq 'use-blk-sparse-dn? ap)) => #f))

        ;; Compact-Act hardware prerequisite
        (let* ((ncpol (make-ctx-governed-wave-policy enable-compact-act?: #f))
               (ncp   (plan-ctx-governed-wave ncpol 7 8 512 98304 500 16384 0)))
          (check (cdr (assq 'use-active-shared? ncp)) => #f)
          (check (cdr (assq 'use-spine-pure? ncp)) => #f)
          (check (cdr (assq 'use-blk-sparse-dn? ncp)) => #f))

        ;; k_min monotonicity
        (let ((k-lo (compose-effective-k-min 8 2 6000 #f))
              (k-md (compose-effective-k-min 8 2 7500 #f))
              (k-hi (compose-effective-k-min 8 2 10000 #f)))
          (check (and (>= k-lo 2) (<= k-lo k-md) (<= k-md k-hi) (= k-hi 8)) => #t))))

    (test-case "3. Live Metal 3 + ARM64 I8MM full governed wave execution & Audit-Exact closure"
      (let* ((n-layers 4)
             (n-experts 32)
             (hdim 512)
             (sffn 512)
             (shffn 256)
             (n-reqs 8)
             (seq-len 64)
             (b-log (* n-reqs seq-len))
             (top-k 8)
             (vocab 4096)
             (czw (czw-open n-layers n-experts hdim sffn shffn b-log top-k 2 256 512))
             (hd  (e2e-head-open vocab hdim n-reqs 256)))
        (check (> czw 0) => #t)
        (check (> hd 0) => #t)
        (dynamic-wind
          void
          (lambda ()
            (let-values (((x toks doms seals spine surp) (mk-live-inputs n-reqs seq-len hdim)))
              (let* ((y-buf (make-f32vector (* b-log hdim) 0.0))
                     (cands (let ((v (make-u32vector 128 0)))
                              (let lp ((i 0))
                                (when (< i 128) (u32vector-set! v i (* i 17)) (lp (+ i 1))))
                              v))
                     (pol-gov (make-ctx-governed-wave-policy
                                zero-penalty-ctx-tokens: 32768
                                hard-ceiling-ctx-tokens: 131072
                                min-router-mass-bps: 7500
                                min-dn-energy-mass-bps: 7500
                                enable-active-shared?: #t
                                enable-spine-pure?: #t
                                req-k-min: 2
                                conv-skip-tau-bps: 200
                                graded-k-ceil-bps: 8500
                                graded-k-floor: 2
                                dn-block-energy-mass-bps: 8500))
                     (pol-aud (make-ctx-governed-wave-policy
                                min-router-mass-bps: 7500
                                min-dn-energy-mass-bps: 7500
                                audit-exact?: #t))
                     (res-gov (execute-ctx-governed-full-wave!
                                czw hd x toks doms seals spine surp cands pol-gov
                                2 2 n-reqs seq-len 0 n-layers hdim y-buf
                                tenant-domain: 7 l-ctx-tokens: 98304 wave-surprisal-bps: 1000 base-epoch: 1))
                     (res-aud (execute-ctx-governed-ring!
                                czw x toks doms seals spine surp pol-aud
                                2 2 n-reqs seq-len 0 n-layers y-buf
                                tenant-domain: 7 l-ctx-tokens: 98304 wave-surprisal-bps: 1000 base-epoch: 10)))
                ;; Governed full wave verifies active-shared, spine-pure, joint mass, zero NaN, zero protected bypass
                (check (cdr (assq 'use-active-shared? res-gov)) => #t)
                (check (cdr (assq 'use-spine-pure? res-gov)) => #t)
                (check (< (cdr (assq 'eff-router-mass-bps res-gov)) 10000) => #t)
                (check (< (cdr (assq 'eff-k-min res-gov)) top-k) => #t)
                (check (= (cdr (assq 'protected-bypassed res-gov)) 0) => #t)
                (check (= (cdr (assq 'nan-inf-count res-gov)) 0) => #t)
                (check (= (cdr (assq 'head-nan-count res-gov)) 0) => #t)
                (check (> (cdr (assq 'e2e-tok-per-sec res-gov)) 0.0) => #t)

                ;; Audit-Exact closure on live Metal 3 silicon
                (check (cdr (assq 'use-active-shared? res-aud)) => #f)
                (check (= (cdr (assq 'eff-router-mass-bps res-aud)) 10000) => #t)
                (check (= (cdr (assq 'eff-k-min res-aud)) top-k) => #t)
                (check (= (cdr (assq 'eff-dn-mass-bps res-aud)) 10000) => #t)
                (check (= (cdr (assq 'protected-bypassed res-aud)) 0) => #t)
                (check (= (cdr (assq 'nan-inf-count res-aud)) 0) => #t))))
          (lambda ()
            (e2e-head-close! hd)
            (czw-close! czw)))))

    (test-case "4. Plane-3 endpoints & Unified 3-Island Gateway Island-2 closure + Red-Team guards"
      (reset-emmu-session-telemetry!)
      (let* ((bank (make-gdn-cartridge-bank max-composed: 8))
             (tbl  (make-empty-trap-syscall-table)))
        (let-values (((oc cc coord) (new-lookahead-prefetch-coordinator 12 8 42 "pol-9001" "src-m")))
          (let-values (((oe ce env) (new-epistemic-microkernel-env 42 "pol-9001" "src-m" "dst-m" bank coord tbl)))
            (let* ((wt (new-async-microkernel-wave-table env))
                   (gw (new-unified-serving-gateway wt)))
        ;; Live Mach UMA headroom through Unified 3-Island Gateway
        (let-values (((c ct b) (dispatch-unified-microkernel-serving-route gw "GET" "/v1/emmu/host/uma-headroom" "")))
          (let ((j (tl-parse-json b)))
            (check c => 200)
            (check (hash-get j "probe_ok") => #t)
            (check (> (hash-get j "total_ram_mib") 0) => #t)
            (check (= (hash-get j "hardware_governed_caps") +cgw-cap-all+) => #t)))

        ;; Governed high-context wave through Unified 3-Island Gateway
        (let ((body (tl-to-json
                      (hash ("tenant_domain" 42)
                            ("n_reqs" 16) ("seq_len" 128) ("vocab_size" 16384)
                            ("top_k" 8) ("sparse_ffn_dim" 512)
                            ("context_tokens" 98304) ("wave_surprisal_bps" 1200)
                            ("live_avail_mib" 16384) ("os_pressure_level" 0)
                            ("obs_gpu_us" 3400) ("obs_lmhead_us" 3000) ("obs_spawn_us" 1200)
                            ("req_cand_lists" '((1 2 3 4) (3 4 5 6)))))))
          (let-values (((c ct b) (dispatch-unified-microkernel-serving-route gw "POST" "/v1/emmu/sessions/governed-wave" body)))
            (let ((j (tl-parse-json b)))
              (check c => 200)
              (check (hash-get j "admit_accel_wave") => #t)
              (check (hash-get j "exec_regime") => "pyramid-accel")
              (check (hash-get j "use_active_shared") => #t)
              (check (hash-get j "use_spine_pure") => #t)
              (check (hash-get j "dispatch_mode") => "async-overlap")
              (check (hash-get j "forced_inline_by_pressure") => #f))))

        ;; Desktop Smoothness #1 pressure injection forces inline + host fallback
        (let ((pbody (tl-to-json
                       (hash ("tenant_domain" 42)
                             ("context_tokens" 98304) ("wave_surprisal_bps" 1200)
                             ("live_avail_mib" 16384) ("os_pressure_level" 1)
                             ("obs_gpu_us" 3400) ("obs_lmhead_us" 3000) ("obs_spawn_us" 1200)
                             ("req_cand_lists" '((1 2 3 4)))))))
          (let-values (((c ct b) (dispatch-unified-microkernel-serving-route gw "POST" "/v1/emmu/sessions/governed-wave" pbody)))
            (let ((j (tl-parse-json b)))
              (check c => 200)
              (check (hash-get j "admit_accel_wave") => #f)
              (check (hash-get j "exec_regime") => "efficiency-host")
              (check (hash-get j "use_active_shared") => #f)
              (check (hash-get j "dispatch_mode") => "inline")
              (check (hash-get j "forced_inline_by_pressure") => #t))))

        ;; Red-Team: zero tenant (403), overflowing u32 tenant (403), invalid surprisal (422), empty subspace (422)
        (let-values (((c0 ct0 b0) (dispatch-unified-microkernel-serving-route
                                    gw "POST" "/v1/emmu/sessions/governed-wave"
                                    (tl-to-json (hash ("tenant_domain" 0) ("req_cand_lists" '((1 2)))))))
                     ((c1 ct1 b1) (dispatch-unified-microkernel-serving-route
                                    gw "POST" "/v1/emmu/sessions/governed-wave"
                                    (tl-to-json (hash ("tenant_domain" 4294967296) ("req_cand_lists" '((1 2)))))))
                     ((c2 ct2 b2) (dispatch-unified-microkernel-serving-route
                                    gw "POST" "/v1/emmu/sessions/governed-wave"
                                    (tl-to-json (hash ("tenant_domain" 9) ("wave_surprisal_bps" 15000) ("req_cand_lists" '((1 2)))))))
                     ((c3 ct3 b3) (dispatch-unified-microkernel-serving-route
                                    gw "POST" "/v1/emmu/sessions/governed-wave"
                                    (tl-to-json (hash ("tenant_domain" 9) ("req_cand_lists" '())))))
                     ((c4 ct4 b4) (dispatch-unified-microkernel-serving-route
                                    gw "GET" "/v1/emmu/sessions/telemetry?tenant_domain=42" "")))
          (check c0 => 403)
          (check c1 => 403)
          (check c2 => 422)
          (check c3 => 422)
          (check c4 => 200)
          (check (= (hash-get (tl-parse-json b4) "waves_observed") 2) => #t)))))))

    (test-case "5. 8x Actor-Fanout concurrent multi-tenant governed-wave stress (bit-exact EMA convergence)"
      (reset-emmu-session-telemetry!)
      (let* ((n-workers 8)
             (n-iters   12)
             (threads
              (let lp ((w 0) (acc '()))
                (if (>= w n-workers)
                    (reverse acc)
                    (let ((tid (+ 200 w)))
                      (lp (+ w 1)
                          (cons
                           (spawn
                            (lambda ()
                              (let ((payload (tl-to-json
                                               (hash ("tenant_domain" tid)
                                                     ("context_tokens" 81920)
                                                     ("wave_surprisal_bps" 1500)
                                                     ("live_avail_mib" 16384)
                                                     ("os_pressure_level" 0)
                                                     ("obs_gpu_us" 3600)
                                                     ("obs_lmhead_us" 2800)
                                                     ("obs_spawn_us" 1200)
                                                     ("req_cand_lists" '((1 2 3) (4 5 6)))))))
                                (let step ((i 0))
                                  (when (< i n-iters)
                                    (let-values (((c ct b) (dispatch-emmu-unified-wave-route
                                                             "POST" "/v1/emmu/sessions/governed-wave" payload)))
                                      (unless (= c 200) (error "fan-out governed-wave failed" c tid)))
                                    (step (+ i 1)))))))
                           acc)))))))
        (for-each thread-join! threads)
        ;; Every single tenant must converge bit-identically (1W == 8W)
        (let ((ref-gpu #f) (ref-lmh #f))
          (let lp ((w 0))
            (when (< w n-workers)
              (let ((tid (+ 200 w)))
                (let-values (((c ct b) (dispatch-emmu-unified-wave-route
                                         "GET" (string-append "/v1/emmu/sessions/telemetry?tenant_domain=" (number->string tid)) "")))
                  (let ((j (tl-parse-json b)))
                    (check c => 200)
                    (check (hash-get j "waves_observed") => n-iters)
                    (if (not ref-gpu)
                        (begin (set! ref-gpu (hash-get j "ema_gpu_us"))
                               (set! ref-lmh (hash-get j "ema_lmhead_us")))
                        (begin (check (hash-get j "ema_gpu_us") => ref-gpu)
                               (check (hash-get j "ema_lmhead_us") => ref-lmh))))))
              (lp (+ w 1)))))))))
