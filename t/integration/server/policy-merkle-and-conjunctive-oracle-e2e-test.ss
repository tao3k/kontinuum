;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 66 End-to-End Integration Suite (`policy-merkle-and-conjunctive-oracle-e2e-test.ss`):
;;;   1. Real C11 `ADR-0105` `seal-and-dedup-policy-merkle-prefix!`:
;;;      - Same tenant + identical `policy_seal` -> full `lcp == nb` sharing (`saved = (B-1)*nb`).
;;;      - Same tenant + different LoRA (`legal-v1` vs `legal-v2`) -> `lcp == 0` disjoint slots!
;;;      - Same tenant + 1-ULP weight-swapped LoRA -> `lcp == 0` disjoint slots!
;;;      - Adversarial forced 32-bit fold collision -> exact 64-bit guard catches collision
;;;        (`collision_guarded = #t`), forces `lcp == 0` & strictly disjoint `phys_slot_map`!
;;;      - Cross-tenant identical policy -> `lcp == 0`; `domain == 0` / empty seal fail-closed!
;;;   2. Multi-LoRA mixed-batch subgroup coalescing (`seal-and-dedup-policy-merkle-subgroups!`):
;;;      - `B=4` (`2x actor`, `2x ref` on same tenant `10` with identical tokens): naive wave-wide
;;;        `lcp == 0` (`saved == 0`) vs subgroup coalescing saving **50%** (`2*nb` blocks!)
;;;        with `verify-phys-slot-map-isolation` proving ZERO cross-LoRA aliasing!
;;;      - Heterogeneous `B=6` (`2x (t10, legal)`, `2x (t10, code)`, `2x (t20, legal)`):
;;;        3 globally disjoint cohorts, `saved == 3*nb`, ZERO cross-tenant or cross-LoRA aliasing!
;;;   3. Parameterized `ADR-0105` periodic hybrid layer schedule (`3 GDN : 1 GQA`) +
;;;      separate GDN vs GQA Merkle hash domain isolation.
;;;   4. Conjunctive multi-oracle verifier (`make-conjunctive-oracle-verifier-handler`,
;;;      `REQ-IDWR-49..50` adaptation) + `prune-failed-policy?: #t` degraded-LoRA isolation:
;;;      - Empty oracle list fails closed (`422`)
;;;      - `SysML v2 = #t, CBMC Z3 = #f` fails closed
;;;      - Oracle throwing exception fails closed (recorded in `audit_log`)
;;;      - Single verified survivor with `prune-failed-policy?: #t` keeps ONLY verified
;;;        `"qwen4:good"` policy (never tainted by failed `"qwen4:bad"` adapter!)
;;;   5. Live `epi-attn` `hot_blocks`/`warm_blocks`/`kv_bytes` telemetry refresh in
;;;      `execute-unified-hybrid-oopp-wave/sse-guarded!` after `'emmu/migrate-block-tiers`.

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :std/test
        :std/os/pid
        :clan/poo/object
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        :tao3k/kontinuum/runtime/emmu-kv/wave-executor
        :tao3k/kontinuum/runtime/emmu-kv/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu-kv/async-overlap-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/merkle-hybrid-graph
        :tao3k/kontinuum/std/lease/moe-exfold-tripath
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/emmu-slab-demotion-governor
        :tao3k/kontinuum/runtime/residency/policy-merkle-prefix
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/hybrid-wave
        :tao3k/kontinuum/runtime/residency/features/delta-strata-control/control-plane
        :tao3k/kontinuum/runtime/residency/features/oopp-wave-sync/wave-sync
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/runtime/continuation/features/dag-effects/effects
        :std/sync/atomic)

(export policy-merkle-and-conjunctive-oracle-e2e-test)

(def (%make-identical-tokens B nb bt)
  (let* ((per (fx* nb bt)) (v (make-u32vector (fx* B per) 0)))
    (let blp ((b 0))
      (when (fx< b B)
        (let ((base (fx* b per)))
          (let ilp ((i 0))
            (when (fx< i per)
              (u32vector-set! v (fx+ base i) (fx+ 500 (fxmodulo (fx* i 41) 32000)))
              (ilp (fx+ i 1)))))
        (blp (fx+ b 1))))
    v))

(def (%synth-f32 n seed scale)
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (modulo (+ (* st 1103515245) 12345) 2147483648))
               (u  (- (/ (exact->inexact (modulo nx 2001)) 1000.0) 1.0)))
          (f32vector-set! v i (* u scale)) (lp (fx+ i 1) nx))))
    v))

(def (%synth-f32-range n seed lo hi)
  (let ((v (make-f32vector n 0.0)) (span (- hi lo)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (modulo (+ (* st 1103515245) 12345) 2147483648))
               (u  (/ (exact->inexact (modulo nx 10001)) 10000.0)))
          (f32vector-set! v i (+ lo (* u span))) (lp (fx+ i 1) nx))))
    v))

(def (%synth-q4k M K seed)
  (let* ((nb (fxquotient K 256)) (v (make-u8vector (* M nb 144) 0)))
    (let lp ((i 0) (st seed))
      (when (fx< i (u8vector-length v))
        (let ((nx (modulo (+ (* st 1103515245) 12345) 2147483648)))
          (u8vector-set! v i (fxand nx #x3F)) (lp (fx+ i 1) nx))))
    v))

(def (%synth-q6k V K seed)
  (let* ((nb (fxquotient K 256)) (v (make-u8vector (* V nb 210) 0)))
    (let lp ((i 0) (st seed))
      (when (fx< i (u8vector-length v))
        (let ((nx (modulo (+ (* st 1103515245) 12345) 2147483648)))
          (u8vector-set! v i (fxand nx #x3F)) (lp (fx+ i 1) nx))))
    v))

(def (%f32-copy src)
  (let* ((n (f32vector-length src)) (dst (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n) (f32vector-set! dst i (f32vector-ref src i)) (lp (fx+ i 1))))
    dst))

(def (%make-tmp-dir (prefix : :string))
  (path-expand (string-append prefix "-" (number->string (getpid)))
               (or (getenv "TMPDIR" #f) "/tmp")))

(def (%rm-rf-dir dir)
  (when (file-exists? dir)
    (for-each (lambda (nm) (with-catch void (lambda () (delete-file (path-expand nm dir)))))
              (with-catch (lambda (_) '()) (lambda () (directory-files dir))))
    (with-catch void (lambda () (delete-directory dir)))))

(def (%write-peft! dir av bv)
  (write-peft-adapter-package!
    dir
    (list (hash ("prefix" "base_model.model.model.layers.0.self_attn.o_proj")
                ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                ("a_f32" av) ("b_f32" bv)))
    default-rank: 2 default-alpha: 2.0 target-modules: '("o_proj")))

(def policy-merkle-and-conjunctive-oracle-e2e-test
  (test-suite "Phase 66: Policy-Sealed Merkle Prefix Dedup & Conjunctive Formal Oracles"

    (test-case "1. Real C11 ADR-0105 policy-sealed Merkle prefix: same-LoRA share, diff-LoRA & 1-ULP & collision isolate"
      (let* ((tmp  (%make-tmp-dir "kont-p66-mk"))
             (d1   (path-expand "l1" tmp))
             (d2   (path-expand "l2" tmp))
             (d1u  (path-expand "l1u" tmp))
             (a1   (%synth-f32 32 1103 0.05)) (b1 (%synth-f32 32 1109 0.05))
             (a2   (%synth-f32 32 1117 0.05)) (b2 (%synth-f32 32 1123 0.05))
             (a1u  (%f32-copy a1))
             (cp   (make-delta-strata-control-plane 20000 #t))
             (B 4) (nb 16) (bt 16)
             (toks (%make-identical-tokens B nb bt))
             (doms (u32vector 10 10 10 10)))
        (f32vector-set! a1u 0 (f32-bits->flonum (+ (flonum->f32-bits (f32vector-ref a1 0)) 1)))
        (unwind-protect
          (begin
            (create-directory* tmp)
            (%write-peft! d1 a1 b1) (%write-peft! d2 a2 b2) (%write-peft! d1u a1u b1)
            (.call cp .load-package! d1 'legal1 10)
            (.call cp .load-package! d2 'legal2 10)
            (let-values (((_o1 _c1 fp1) (.call cp .policy-fingerprint "qwen4:legal1" 10))
                         ((_o2 _c2 fp2) (.call cp .policy-fingerprint "qwen4:legal2" 10)))
              (let ((s1 (hash-get fp1 "policy_seal"))
                    (s2 (hash-get fp2 "policy_seal")))
                ;; Fail-closed on zero domain or empty seal
                (check-exception
                  (seal-and-dedup-policy-merkle-prefix!
                    toks (u32vector 10 0 10 10) (list s1 s1 s1 s1) B nb bt +emmu-layer-kind-gqa-mix1024x+)
                  true)
                (check-exception
                  (seal-and-dedup-policy-merkle-prefix!
                    toks doms (list s1 "" s1 s1) B nb bt +emmu-layer-kind-gqa-mix1024x+)
                  true)
                ;; Same tenant + SAME LoRA policy -> full `lcp = nb` sharing (`saved = 3 * nb`)!
                (let ((rs (seal-and-dedup-policy-merkle-prefix!
                            toks doms (list s1 s1 s1 s1) B nb bt +emmu-layer-kind-gqa-mix1024x+)))
                  (check (hash-get rs "lcp_blocks") => nb)
                  (check (hash-get rs "saved_blocks") => (* 3 nb))
                  (check (hash-get rs "dedup_blocks") => nb)
                  (check (verify-phys-slot-map-isolation
                           (hash-get rs "phys_slot_map") doms (list s1 s1 s1 s1) B nb) => #t))
                ;; Same tenant + DIFFERENT LoRA (`legal1` vs `legal2`) -> `lcp == 0`, 0 aliasing!
                (let* ((seals-mix (list s1 s1 s2 s1))
                       (rm (seal-and-dedup-policy-merkle-prefix!
                             toks doms seals-mix B nb bt +emmu-layer-kind-gqa-mix1024x+)))
                  (check (hash-get rm "lcp_blocks") => 0)
                  (check (hash-get rm "saved_blocks") => 0)
                  (check (hash-get rm "dedup_blocks") => (* B nb))
                  (check (verify-phys-slot-map-isolation
                           (hash-get rm "phys_slot_map") doms seals-mix B nb) => #t))
                ;; Adversarial forced 32-bit fold collision -> exact 64-bit guard forces `lcp = 0`!
                (let* ((seals-col (list s1 s2 s1 s2))
                       (rc (seal-and-dedup-policy-merkle-prefix!
                             toks doms seals-col B nb bt +emmu-layer-kind-gqa-mix1024x+
                             domain-derive-fn: (lambda (_d _s) 77777))))
                  (check (hash-get rc "collision_guarded") => #t)
                  (check (hash-get rc "lcp_blocks") => 0)
                  (check (hash-get rc "saved_blocks") => 0)
                  (check (verify-phys-slot-map-isolation
                           (hash-get rc "phys_slot_map") doms seals-col B nb) => #t))
                ;; Swap `legal1` to 1-ULP-perturbed `d1u` -> distinct seal -> `lcp == 0`!
                (.call cp .swap-package! 'legal1 d1u 'legal1 10)
                (let-values (((_o3 _c3 fp1u) (.call cp .policy-fingerprint "qwen4:legal1" 10)))
                  (let* ((s1u (hash-get fp1u "policy_seal"))
                         (ru  (seal-and-dedup-policy-merkle-prefix!
                                toks doms (list s1 s1u s1 s1) B nb bt +emmu-layer-kind-gqa-mix1024x+)))
                    (check (not (equal? s1 s1u)) => #t)
                    (check (hash-get ru "lcp_blocks") => 0)
                    (check (verify-phys-slot-map-isolation
                             (hash-get ru "phys_slot_map") doms (list s1 s1u s1 s1) B nb) => #t))))))
          (begin (%rm-rf-dir d1) (%rm-rf-dir d2) (%rm-rf-dir d1u) (%rm-rf-dir tmp)))))

    (test-case "2. Multi-LoRA & multi-tenant subgroup coalescing recovers 50% prefix savings with ZERO aliasing"
      ;; RLVR B=4 (2x actor, 2x ref, same tenant 10, identical prompt tokens)
      (let* ((nb 12) (bt 16)
             (t4 (%make-identical-tokens 4 nb bt))
             (d4 (u32vector 10 10 10 10))
             (s4 '("actor-seal-0001" "ref-seal-0002" "actor-seal-0001" "ref-seal-0002"))
             (naive (seal-and-dedup-policy-merkle-prefix! t4 d4 s4 4 nb bt +emmu-layer-kind-gqa-mix1024x+))
             (sub4  (seal-and-dedup-policy-merkle-subgroups! t4 d4 s4 4 nb bt +emmu-layer-kind-gqa-mix1024x+)))
        (check (hash-get naive "saved_blocks") => 0)
        (check (hash-get sub4 "cohort_count") => 2)
        (check (hash-get sub4 "saved_blocks") => (* 2 nb))
        (check (hash-get sub4 "dedup_blocks") => (* 2 nb))
        (check (verify-phys-slot-map-isolation (hash-get sub4 "phys_slot_map") d4 s4 4 nb) => #t))
      ;; Heterogeneous B=6 across 2 tenants x 2 adapters -> 3 globally disjoint cohorts!
      (let* ((nb 8) (bt 16)
             (t6 (%make-identical-tokens 6 nb bt))
             (d6 (u32vector 10 10 20 10 20 10))
             (s6 '("legal" "code" "legal" "legal" "legal" "code"))
             (sub6 (seal-and-dedup-policy-merkle-subgroups! t6 d6 s6 6 nb bt +emmu-layer-kind-gdn-5tier+)))
        (check (hash-get sub6 "cohort_count") => 3)
        (check (hash-get sub6 "saved_blocks") => (* 3 nb))
        (check (hash-get sub6 "dedup_blocks") => (* 3 nb))
        (check (verify-phys-slot-map-isolation (hash-get sub6 "phys_slot_map") d6 s6 6 nb) => #t)
        ;; Verify periodic hybrid layer schedule (`3 GDN : 1 GQA` over 8 layers)
        (let ((sched (make-periodic-hybrid-layer-schedule 8 3)))
          (check (u8vector-length sched) => 8)
          (check (u8vector-ref sched 0) => +emmu-layer-kind-gdn-5tier+)
          (check (u8vector-ref sched 3) => +emmu-layer-kind-gqa-mix1024x+))))

    (test-case "3. Conjunctive multi-oracle verifier (REQ-IDWR-49..50) + prune-failed-policy LoRA taint isolation"
      (let* ((tmp (%make-tmp-dir "kont-p66-orc"))
             (dg  (path-expand "good" tmp))
             (db  (path-expand "bad" tmp))
             (cp  (make-delta-strata-control-plane 20000 #t))
             (tl  (make-policy-bound-timeline)))
        (unwind-protect
          (begin
            (create-directory* tmp)
            (%write-peft! dg (%synth-f32 32 1201 0.05) (%synth-f32 32 1213 0.05))
            (%write-peft! db (%synth-f32 32 1217 0.05) (%synth-f32 32 1223 0.05))
            (.call cp .load-package! dg 'good 10)
            (.call cp .load-package! db 'bad 10)
            (.call tl .record-turn! "t0" 1 "qwen4" 10 cp)
            (.call tl .fork-branch! "t0" 1 "b-good" 10)
            (.call tl .fork-branch! "t0" 1 "b-bad" 10)
            (.call tl .record-turn! "b-good" 11 "qwen4:good" 10 cp)
            (.call tl .record-turn! "b-bad"  22 "qwen4:bad"  10 cp)
            ;; (a) Empty oracle list ALWAYS fails closed!
            (let ((r0 (with-oopp-effect-policy
                        (list (make-conjunctive-oracle-verifier-handler '())
                              (make-epistemic-merge-judge-handler (lambda (_b _c _m) 950) 650))
                        (lambda () (execute-judged-dag-merge! tl cp "m0" "b-good" "b-bad" 10)))))
              (check (hash-get r0 "ok") => #f)
              (check (hash-get r0 "code") => 422))
            ;; (b) Raising oracle fails closed and records error in audit log
            (let* ((alog (make-atomic-box '()))
                   (re   (with-oopp-effect-policy
                           (list (make-conjunctive-oracle-verifier-handler
                                   (list (cons "sysml-v2" (lambda (_b _c _m) #t))
                                         (cons "cbmc-z3"  (lambda (_b _c _m) (error "solver timeout"))))
                                   audit-log-box: alog)
                                 (make-epistemic-merge-judge-handler (lambda (_b _c _m) 950) 650))
                           (lambda () (execute-judged-dag-merge! tl cp "me" "b-good" "b-bad" 10)))))
              (check (hash-get re "ok") => #f)
              (check (hash-get re "code") => 422)
              (check (length (atomic-box-ref alog)) => 2))
            ;; (c) Dual oracle (`SysML v2 AND CBMC Z3`): `b-good` passes both, `b-bad` fails CBMC!
            ;; With `prune-failed-policy?: #t`, materialized `m-clean` keeps ONLY `"qwen4:good"`
            ;; — ZERO contamination from failed `"qwen4:bad"`!
            (let* ((alog (make-atomic-box '()))
                   (rc   (with-oopp-effect-policy
                           (list (make-conjunctive-oracle-verifier-handler
                                   (list (cons "sysml-v2" (lambda (_b _c _m) #t))
                                         (cons "cbmc-z3"  (lambda (b _c _m) (equal? b "b-good"))))
                                   audit-log-box: alog)
                                 (make-epistemic-merge-judge-handler (lambda (_b _c _m) 900) 650))
                           (lambda () (execute-judged-dag-merge!
                                        tl cp "m-clean" "b-good" "b-bad" 10
                                        materialize?: #t prune-failed-policy?: #t)))))
              (check (hash-get rc "ok") => #t)
              (check (hash-get rc "status") => 'merged-pruned-policy)
              (check (hash-get rc "policy_pruned") => #t)
              (check (hash-get rc "kept_model_spec") => "qwen4:good")
              (check (hash-get rc "pruned_model_spec") => "qwen4:bad")
              (let ((tip (car (reverse (.call tl .session-history "m-clean")))))
                (check (hash-get tip "model_spec") => "qwen4:good")
                (check (hash-get tip "cursor_tok") => 11))))
          (begin (%rm-rf-dir dg) (%rm-rf-dir db) (%rm-rf-dir tmp)))))

    (test-case "4. Live epi-attn hot_blocks/warm_blocks/kv_bytes refresh on reused mixed-q4 plan after migration"
      (let* ((pool (create-worker-slab-pool 9))
             (mode (if (substrate-has-i8mm?) +i8mm-mode-smmla+ +i8mm-mode-scalar+))
             (nh 8) (T 4) (dk 32) (dv 32)
             (g-s0 (%synth-f32 (* nh dk dv) 1301 0.1))
             (g-q  (%synth-f32 (* nh T dk) 1303 0.2))
             (g-k  (%synth-f32 (* nh T dk) 1307 0.2))
             (g-v  (%synth-f32 (* nh T dv) 1319 0.2))
             (g-a  (%synth-f32-range (* nh T) 1321 0.75 0.92))
             (g-b  (%synth-f32-range (* nh T) 1327 0.08 0.20))
             (B 4) (nq 8) (nkv 2) (nb 16) (nk 4) (bt 16) (hd 32) (H (* nq hd))
             (kv-sz (* nkv nb bt hd))
             (a-q   (make-f32vector (* B H) 0.2))
             (a-k32 (%synth-f32 kv-sz 1361 0.25))
             (a-v32 (%synth-f32 kv-sz 1367 0.20))
             (kmin  (make-u16vector (* nkv nb hd) (flonum->f16-bits -0.05)))
             (kmax  (make-u16vector (* nkv nb hd) (flonum->f16-bits 0.05)))
             (bdom  (make-u32vector (* nkv nb) 42))
             (bseq  (make-u32vector (* nkv nb) 4))
             (a-rd  (make-u32vector B 42))
             ;; Reuse the EXACT SAME precompiled `pmq` across both waves!
             (pmq   (compile-emmu-mixed-kv-2d-plan B nq nkv nb bt hd 42 a-rd
                      (make-emmu-mixed-kv-tier-table nkv nb 2 2) 2 2 0.4 4))
             (M-ffn 64) (V 512) (C 16)
             (v-cnd (make-u32vector C 0))
             (pre-n (:- (simd-q8-prepack-bytes B H) :fixnum))
             (hpol  (compile-emmu-tier-hysteresis-policy 1500 300 2 4))
             (gov   (make-emmu-slab-demotion-governor nkv nb bt hd a-k32 a-v32
                      n-sink: 2 n-local: 2 k-min-u16: kmin k-max-u16: kmax
                      blk-dom-u32: bdom blk-seq-u32: bseq))
             (epi-b (make-atomic-box #f)))
        (let lp ((i 0)) (when (fx< i C) (u32vector-set! v-cnd i (fx* i 23)) (lp (fx+ i 1))))
        (let ((run-w
                (lambda (ep probes)
                  (let ((cfg (hash ("slab_pool" pool) ("domain_tag" 42)
                                   ("kv_backend_select?" #t) ("host_pressure" 3)
                                   ("kv_slab_governor" gov) ("wave_epoch" ep)
                                   ("block_migration_probes" probes)
                                   ("gdn_plan" (compile-gdn-chunk-wave-plan nh T dk dv #t 4))
                                   ("gdn_s" (%f32-copy g-s0)) ("gdn_q" g-q) ("gdn_k" g-k) ("gdn_v" g-v)
                                   ("gdn_alpha" g-a) ("gdn_beta" g-b)
                                   ("gdn_delta" (make-f32vector (* nh T dv) 0.0))
                                   ("gdn_out"   (make-f32vector (* nh T dv) 0.0))
                                   ("proposed_commit_len" 2)
                                   ("attn_plan" (compile-emmu-batched-super32-plan B nq nkv nb nk bt hd 42 a-rd 4))
                                   ("attn_mixed_q4_plan" pmq)
                                   ("attn_q" a-q)
                                   ("attn_kept_out" (make-u32vector (fxarithmetic-shift-right nq 1) 0))
                                   ("attn_rdoms" a-rd) ("attn_kept" (u32vector 0 1 14 15))
                                   ("attn_vis" (make-u8vector (* B nk) 1))
                                   ("attn_out" (make-f32vector (* B H) 0.0))
                                   ("moe_probes" '((0 5 9 4000)))
                                   ("ffn_plan" (compile-fused-ffn-wave-plan 'swiglu B M-ffn H 4))
                                   ("ffn_x" (%synth-f32 (* B H) 1373 0.3))
                                   ("ffn_wq4k" (%synth-q4k M-ffn H 1381))
                                   ("ffn_out" (make-f32vector (* B M-ffn) 0.0)) ("ffn_mode" mode)
                                   ("vocab_plan" (compile-vocab-wave-plan B V H 8 C 3.0 4))
                                   ("vocab_x" (%synth-f32 (* B H) 1399 0.5))
                                   ("vocab_wn" (%synth-f32 H 1409 0.8)) ("vocab_eps" 1.0e-6)
                                   ("vocab_prepack" (make-u8vector pre-n 0))
                                   ("vocab_wq6k" (%synth-q6k V H 1423))
                                   ("vocab_cands" v-cnd)
                                   ("vocab_out" (make-f32vector (* B C) 0.0)) ("vocab_mode" -1))))
                    (with-oopp-effect-policy
                      (list (make-sse-disconnect-abort-handler (lambda (_) #t))
                            (make-pressure-adaptive-kv-backend-handler)
                            (make-hysteresis-block-migration-handler hpol)
                            (make-delta-strata-resolver-handler (make-delta-stratum-registry 20000 #t))
                            (make-exfold-cold-expert-handler
                              (make-protected-spine-mask '(0 1 15)) '(2)
                              (make-exfold-table '((0 9 2 10000 80))))
                            (make-epistemic-attention-telemetry-handler epi-b)
                            (make-epistemic-vocab-entropy-handler 'allow)
                            (make-gdn-commit-policy-handler #f))
                      (lambda () (execute-unified-hybrid-oopp-wave/sse-guarded! cfg)))))))
          ;; Wave 1 starts with 8 hot / 24 warm, promotes 2 interior blocks (6, 7) -> 10 hot / 22 warm
          (run-w 1 '((0 6 2000 5) (0 7 2100 5)))
          (let ((kb1 (hash-get (atomic-box-ref epi-b) "kv_bytes")))
            ;; Wave 2 reuses the SAME `pmq` (static hot=8!) -> live `epi-attn` MUST report 10 hot / 22 warm!
            (run-w 2 '())
            (let ((e2 (atomic-box-ref epi-b)))
              (check (emmu-mixed-kv-2d-plan-hot-blocks pmq) => 8)
              (check (hash-get e2 "hot_blocks") => 10)
              (check (hash-get e2 "warm_blocks") => 22)
              (check (> (hash-get e2 "kv_bytes") kb1) => #t))))))))
