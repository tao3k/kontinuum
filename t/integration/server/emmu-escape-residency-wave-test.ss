;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Hardware E2E, Red-Team & 8x Actor-Fanout Stress Suite
;;; for ADR-0117 (Escape-Velocity x Autonomous Cold-Tail VPT Residency x
;;; Anti-Trap Causal Firewall Closed-Loop Mega-Wave Engine).

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime
        :tao3k/kontinuum/runtime/emmu-kv/escape-residency-wave
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving)

(export emmu-escape-residency-wave-test)

(def (mk-erw-inputs n-reqs seq-len hdim)
  (let* ((b-log (* n-reqs seq-len))
         (x     (make-f32vector (* b-log hdim) 0.0))
         (toks  (make-u32vector b-log 0))
         (doms  (make-u32vector n-reqs 7))
         (seals (make-u64vector n-reqs 9001))
         (sw    (quotient (+ b-log 31) 32))
         (spine (make-u32vector sw 0))
         (surp  (make-f32vector b-log 0.14)))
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

(def emmu-escape-residency-wave-test
  (test-suite "ADR-0117 Escape-Velocity x Autonomous Cold-Tail VPT Residency x Causal Firewall"

    (test-case "1. Hardware capability mask & pure formal policy invariants"
      (let ((caps (escape-residency-wave-caps)))
        (check (fixnum? caps) => #t)
        (check (= caps +erw-cap-all+) => #t)
        (check (emmu-has-escape-residency-wave?) => #t))

      ;; Strict u32 tenant seal
      (check (erw-valid-tenant-domain? 0) => #f)
      (check (erw-valid-tenant-domain? -5) => #f)
      (check (erw-valid-tenant-domain? 4294967296) => #f)
      (check (erw-valid-tenant-domain? 1) => #t)
      (check (erw-valid-tenant-domain? 4294967295) => #t)

      ;; Causal Firewall state machine: trip -> unverified reset rejected -> verified clean reset succeeds
      (let ((fw (make-causal-firewall-state 77)))
        (check (CausalFirewallState-quarantined? fw) => #f)
        (let ((r1 (step-causal-firewall! fw 'trip #f #t)))
          (check (cdr (assq 'quarantined? r1)) => #t)
          (check (cdr (assq 'trip-count r1)) => 1))
        (let ((r2 (step-causal-firewall! fw 'reset #f #t)))
          (check (cdr (assq 'quarantined? r2)) => #t)
          (check (cdr (assq 'transition-ok? r2)) => #f))
        (let ((r3 (step-causal-firewall! fw 'reset #t #f)))
          (check (cdr (assq 'quarantined? r3)) => #t)
          (check (cdr (assq 'transition-ok? r3)) => #f))
        (let ((r4 (step-causal-firewall! fw 'reset #t #t)))
          (check (cdr (assq 'quarantined? r4)) => #f)
          (check (cdr (assq 'transition-ok? r4)) => #t)
          (check (cdr (assq 'reset-count r4)) => 1)))

      ;; Autonomous Residency 5-state invariants
      (check (plan-residency-action #t #f 0 16384 4096 10240 #t #t 64 12 4 2) => 'restore-full)
      (check (plan-residency-action #f #t 0 16384 4096 10240 #t #t 64 12 4 2) => 'restore-full)
      (check (plan-residency-action #f #f 2 16384 4096 10240 #f #t 64 12 4 2) => 'suspend-host)
      (check (plan-residency-action #f #f 0 1536  4096 10240 #f #t 64 12 4 2) => 'suspend-host)
      (check (plan-residency-action #f #f 1 8192  4096 10240 #f #f 64 2  4 2) => 'steady-full)
      (check (plan-residency-action #f #f 1 8192  4096 10240 #f #f 64 12 4 2) => 'migrate-cold)
      (check (plan-residency-action #f #f 0 16384 4096 10240 #t #f 64 12 4 2) => 'steady-tiered)

      ;; Escape compaction & honest dual metric
      (let ((e-ok (plan-escape-compaction 77 256 144 64 #t #t #t #t 16 #f #f))
            (e-fw (plan-escape-compaction 77 256 144 64 #t #t #t #t 16 #f #t))
            (e-dw (plan-escape-compaction 77 256 0   64 #f #t #t #t 64 #f #f))
            (e-fl (plan-escape-compaction 77 256 300 100 #t #t #t #t 16 #f #f)))
        (check (cdr (assq 'residual-tokens e-ok)) => 48)
        (check (> (cdr (assq 'escape-gain-bps e-ok)) 50000) => #t)
        (check (cdr (assq 'residual-tokens e-fw)) => 256)
        (check (cdr (assq 'escape-gain-bps e-fw)) => 10000)
        (check (cdr (assq 'plane-a-admitted? e-dw)) => #f)
        (check (cdr (assq 'residual-tokens e-fl)) => 1)
        (check (compute-effective-task-tok-s 900000 256 256) => 900000)
        (check (compute-effective-task-tok-s 900000 256 64) => 3600000))

      ;; TDP QoS E-core pacing
      (check (select-tdp-qos-tier 200 3000 #t) => 'efficiency-bg)
      (check (select-tdp-qos-tier 4000 3000 #t) => 'utility-paced)
      (check (select-tdp-qos-tier 5000 3000 #t) => 'interactive-p))

    (test-case "2. Live Apple Silicon Metal 3 + ARM64 I8MM autonomous migration, escape, quarantine rollback & pressure suspend"
      (let* ((n-layers 4)
             (n-experts 32)
             (hdim 512)
             (sffn 256)
             (shffn 256)
             (n-reqs 8)
             (seq-len 64)
             (b-log (* n-reqs seq-len))
             (top-k 4)
             (vocab 4096)
             (czw (czw-open n-layers n-experts hdim sffn shffn b-log top-k 2 256 512))
             (hd  (e2e-head-open vocab hdim n-reqs 256)))
        (check (> czw 0) => #t)
        (check (> hd 0) => #t)
        (dynamic-wind
          void
          (lambda ()
            (let-values (((x toks doms seals spine surp) (mk-erw-inputs n-reqs seq-len hdim)))
              (let* ((y-buf (make-f32vector (* b-log hdim) 0.0))
                     (cands (let ((v (make-u32vector 128 0)))
                              (let lp ((i 0))
                                (when (< i 128) (u32vector-set! v i (* i 17)) (lp (+ i 1))))
                              v))
                     (pol-auto (make-escape-residency-policy
                                 allow-plane-b?: #t
                                 allow-plane-a?: #t
                                 draft-window: 16
                                 auto-tier-requested?: #t
                                 min-hot-floor: 4
                                 audit-exact?: #f))
                     ;; Wave 1: starts in Full Q4_K -> triggers autonomous single-CB cold-tail Q2 migration!
                     (w1 (execute-escape-residency-full-wave!
                           czw hd x toks doms seals spine surp cands
                           2 2 n-reqs seq-len 0 n-layers 7 pol-auto y-buf
                           total-task-tokens: 256 cand-think-elide: 144 cand-jump-fwd: 64
                           n-hot-experts: 8 l-ctx-tokens: 98304 wave-surprisal-bps: 1000
                           base-epoch: 1))
                     ;; Wave 2: already tiered -> steady-tiered with 0 migration overhead!
                     (w2 (execute-escape-residency-full-wave!
                           czw hd x toks doms seals spine surp cands
                           2 2 n-reqs seq-len 0 n-layers 7 pol-auto y-buf
                           total-task-tokens: 256 cand-think-elide: 144 cand-jump-fwd: 64
                           n-hot-experts: 8 l-ctx-tokens: 98304 wave-surprisal-bps: 1000
                           base-epoch: 10))
                     ;; Wave 3: Causal Firewall quarantine -> automatic 0-ULP Full Q4_K rollback & 0 escape!
                     (w3 (execute-escape-residency-full-wave!
                           czw hd x toks doms seals spine surp cands
                           2 2 n-reqs seq-len 0 n-layers 7 pol-auto y-buf
                           total-task-tokens: 256 cand-think-elide: 144 cand-jump-fwd: 64
                           firewall-quarantined?: #t
                           n-hot-experts: 8 l-ctx-tokens: 98304 wave-surprisal-bps: 1000
                           base-epoch: 20))
                     ;; Wave 4: Critical OS pressure injection -> fail-closed suspend-host (rc = -12)
                     (w4 (execute-escape-residency-ring!
                           czw x toks doms seals spine surp
                           2 2 n-reqs seq-len 0 n-layers 7 pol-auto y-buf
                           override-uma?: #t override-avail-mib: 12000 override-pressure: 2
                           base-epoch: 30)))
                ;; Wave 1 assertions
                (check (cdr (assq 'ok? w1)) => #t)
                (check (cdr (assq 'head-ok? w1)) => #t)
                (check (cdr (assq 'residency-action w1)) => 'migrate-cold)
                (check (cdr (assq 'q2-active-after? w1)) => #t)
                (check (> (cdr (assq 'ram-savings-pct w1)) 20.0) => #t)
                (check (= (cdr (assq 'residual-tokens w1)) 48) => #t)
                (check (> (cdr (assq 'full-effective-task-tok-s w1))
                          (cdr (assq 'full-raw-e2e-tok-s w1))) => #t)
                (check (= (cdr (assq 'nan-count w1)) 0) => #t)
                (check (= (cdr (assq 'head-nan-count w1)) 0) => #t)
                (check (= (cdr (assq 'prot-bypass w1)) 0) => #t)

                ;; Wave 2 assertions
                (check (cdr (assq 'ok? w2)) => #t)
                (check (cdr (assq 'residency-action w2)) => 'steady-tiered)
                (check (cdr (assq 'q2-active-after? w2)) => #t)
                (check (= (cdr (assq 'migration-gpu-ms w2)) 0.0) => #t)

                ;; Wave 3 assertions (Firewall quarantine 0-ULP rollback)
                (check (cdr (assq 'ok? w3)) => #t)
                (check (cdr (assq 'residency-action w3)) => 'restore-full)
                (check (cdr (assq 'q2-active-after? w3)) => #f)
                (check (cdr (assq 'effective-audit-exact? w3)) => #t)
                (check (= (cdr (assq 'think-elided-tokens w3)) 0) => #t)
                (check (= (cdr (assq 'jump-fwd-tokens w3)) 0) => #t)
                (check (= (cdr (assq 'residual-tokens w3)) 256) => #t)
                (check (= (cdr (assq 'nan-count w3)) 0) => #t)

                ;; Wave 4 assertions (Desktop Smoothness #1 fail-closed suspend)
                (check (cdr (assq 'ok? w4)) => #f)
                (check (cdr (assq 'rc w4)) => -12)
                (check (cdr (assq 'residency-action w4)) => 'suspend-host))))
          (lambda ()
            (e2e-head-close! hd)
            (czw-close! czw)))))

    (test-case "3. Plane-3 Unified 3-Island Gateway closure, Causal Firewall drill & Red-Team guards"
      (reset-emmu-session-telemetry!)
      (let* ((bank (make-gdn-cartridge-bank max-composed: 8))
             (tbl  (make-empty-trap-syscall-table)))
        (let-values (((oc cc coord) (new-lookahead-prefetch-coordinator 12 8 42 "pol-9001" "src-m")))
          (let-values (((oe ce env) (new-epistemic-microkernel-env 42 "pol-9001" "src-m" "dst-m" bank coord tbl)))
            (let* ((wt (new-async-microkernel-wave-table env))
                   (gw (new-unified-serving-gateway wt))
                   (mk-wave-body
                     (lambda (ten cold? auto? plvl)
                       (tl-to-json
                         (hash ("tenant_domain" ten)
                               ("n_reqs" 16) ("seq_len" 128) ("vocab_size" 16384)
                               ("top_k" 8) ("sparse_ffn_dim" 512)
                               ("n_experts" 64) ("n_hot_pinned" 12) ("min_hot_floor" 4) ("n_banks" 2)
                               ("cold_tier_active" cold?) ("auto_tier_requested" auto?)
                               ("total_task_tokens" 256) ("candidate_think_elide" 144) ("candidate_jump_fwd" 64)
                               ("draft_window" 16) ("verified_milestone" #t) ("dred_clean" #t)
                               ("live_avail_mib" 12288) ("os_pressure_level" plvl)
                               ("obs_gpu_us" 3400) ("obs_lmhead_us" 200) ("obs_spawn_us" 1200)
                               ("raw_neural_tok_s" 900000)
                               ("req_cand_lists" '((1 2 3 4) (3 4 5 6))))))))

              ;; Red-Team: zero & u32-overflow tenants rejected with 403
              (let-values (((c1 ct1 b1) (dispatch-unified-microkernel-serving-route gw "POST" "/v1/emmu/sessions/firewall"
                                          (tl-to-json (hash ("tenant_domain" 0) ("action" "trip")))))
                           ((c2 ct2 b2) (dispatch-unified-microkernel-serving-route gw "POST" "/v1/emmu/sessions/escape-residency-wave"
                                          (mk-wave-body 4294967296 #f #t 0))))
                (check c1 => 403)
                (check c2 => 403))

              ;; Nominal auto-tier escape wave on tenant 42
              (let-values (((c _ b) (dispatch-unified-microkernel-serving-route gw "POST" "/v1/emmu/sessions/escape-residency-wave"
                                      (mk-wave-body 42 #f #t 0))))
                (let ((j (tl-parse-json b)))
                  (check c => 200)
                  (check (hash-get j "admit_accel_wave") => #t)
                  (check (hash-get j "residency_action") => "migrate-cold")
                  (check (hash-get j "post_cold_tier_active") => #t)
                  (check (hash-get j "tdp_qos_tier") => "efficiency-bg")
                  (check (hash-get j "residual_tokens") => 48)
                  (check (> (hash-get j "effective_task_tok_s") (hash-get j "raw_neural_tok_s")) => #t)))

              ;; Trip Causal Firewall on tenant 42; tenant 99 remains isolated & accelerated!
              (let-values (((c _ b) (dispatch-unified-microkernel-serving-route gw "POST" "/v1/emmu/sessions/firewall"
                                      (tl-to-json (hash ("tenant_domain" 42) ("action" "trip"))))))
                (let ((j (tl-parse-json b)))
                  (check c => 200)
                  (check (hash-get j "quarantined") => #t)
                  (check (hash-get j "trip_count") => 1)))

              ;; Unverified reset rejected with HTTP 409 (stays quarantined!)
              (let-values (((c _ b) (dispatch-unified-microkernel-serving-route gw "POST" "/v1/emmu/sessions/firewall"
                                      (tl-to-json (hash ("tenant_domain" 42) ("action" "reset") ("verified_recovery" #f))))))
                (let ((j (tl-parse-json b)))
                  (check c => 409)
                  (check (hash-get j "quarantined") => #t)))

              ;; Quarantined tenant 42 forced to restore-full & 0 escape; tenant 99 unaffected!
              (let-values (((c42 ct42 b42) (dispatch-unified-microkernel-serving-route gw "POST" "/v1/emmu/sessions/escape-residency-wave"
                                             (mk-wave-body 42 #t #t 0)))
                           ((c99 ct99 b99) (dispatch-unified-microkernel-serving-route gw "POST" "/v1/emmu/sessions/escape-residency-wave"
                                             (mk-wave-body 99 #f #t 0))))
                (let ((j42 (tl-parse-json b42))
                      (j99 (tl-parse-json b99)))
                  (check c42 => 200)
                  (check (hash-get j42 "firewall_quarantined") => #t)
                  (check (hash-get j42 "effective_audit_exact") => #t)
                  (check (hash-get j42 "residency_action") => "restore-full")
                  (check (hash-get j42 "residual_tokens") => 256)
                  (check (= (hash-get j42 "effective_task_tok_s") 900000) => #t)
                  (check c99 => 200)
                  (check (hash-get j99 "firewall_quarantined") => #f)
                  (check (hash-get j99 "residency_action") => "migrate-cold")
                  (check (hash-get j99 "residual_tokens") => 48)))

              ;; Verified clean reset clears tenant 42 quarantine
              (let-values (((c _ b) (dispatch-unified-microkernel-serving-route gw "POST" "/v1/emmu/sessions/firewall"
                                      (tl-to-json (hash ("tenant_domain" 42) ("action" "reset")
                                                        ("verified_recovery" #t) ("dred_clean" #t))))))
                (let ((j (tl-parse-json b)))
                  (check c => 200)
                  (check (hash-get j "quarantined") => #f)
                  (check (hash-get j "reset_count") => 1)))

              ;; Critical pressure suspends host & forces inline dispatch
              (let-values (((c _ b) (dispatch-unified-microkernel-serving-route gw "POST" "/v1/emmu/sessions/escape-residency-wave"
                                      (mk-wave-body 42 #f #t 2))))
                (let ((j (tl-parse-json b)))
                  (check c => 200)
                  (check (hash-get j "admit_accel_wave") => #f)
                  (check (hash-get j "residency_action") => "suspend-host")
                  (check (hash-get j "forced_inline_by_pressure") => #t)
                  (check (hash-get j "dispatch_mode") => "inline"))))))))

    (test-case "4. 8x Actor-Fanout multi-tenant bit-exact parity stress (1W == 8W)"
      (reset-emmu-session-telemetry!)
      (let* ((run-worker
               (lambda (wid)
                 (let ((ten (+ 500 wid)))
                   (let-values (((c1 ct1 b1)
                                 (dispatch-emmu-unified-wave-route
                                   "POST" "/v1/emmu/sessions/firewall"
                                   (tl-to-json (hash ("tenant_domain" ten) ("action" "trip")))))
                                ((c2 ct2 b2)
                                 (dispatch-emmu-unified-wave-route
                                   "POST" "/v1/emmu/sessions/firewall"
                                   (tl-to-json (hash ("tenant_domain" ten) ("action" "reset")
                                                     ("verified_recovery" #t) ("dred_clean" #t)))))
                                ((c3 ct3 b3)
                                 (dispatch-emmu-unified-wave-route
                                   "POST" "/v1/emmu/sessions/escape-residency-wave"
                                   (tl-to-json
                                     (hash ("tenant_domain" ten)
                                           ("n_experts" 64) ("n_hot_pinned" 12) ("min_hot_floor" 4)
                                           ("auto_tier_requested" #t)
                                           ("total_task_tokens" 256) ("candidate_think_elide" 144) ("candidate_jump_fwd" 64)
                                           ("live_avail_mib" 12288) ("os_pressure_level" 0)
                                           ("obs_gpu_us" 3400) ("obs_lmhead_us" 200) ("obs_spawn_us" 1200)
                                           ("raw_neural_tok_s" 900000)
                                           ("req_cand_lists" '((1 2 3 4) (3 4 5 6))))))))
                     (let ((j (tl-parse-json b3)))
                       (list c1 c2 c3
                             (hash-get j "residency_action")
                             (hash-get j "residual_tokens")
                             (hash-get j "effective_task_tok_s")
                             (hash-get j "tdp_qos_tier")))))))
             (ref-1w (run-worker 0))
             (threads (let lp ((i 1) (acc '()))
                        (if (> i 8) (reverse acc)
                          (lp (+ i 1)
                              (cons (thread-start! (make-thread (lambda () (run-worker i)))) acc)))))
             (res-8w (map thread-join! threads)))
        (check (equal? ref-1w '(200 200 200 "migrate-cold" 48 4800000 "efficiency-bg")) => #t)
        (for-each (lambda (r) (check (equal? r ref-1w) => #t)) res-8w)))))
