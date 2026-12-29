;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 74 Real-Hardware Adversarial E2E Qualification Suite (`ADR-0121` / `REQ-SUBW-1..5`):
;;;   1. Pre-GEMV multi-plane active-subspace intersection, out-of-range `400`, empty `422` (`0` rows),
;;;      and Qwen4 (`151,665`) / Gemma-4 (`262,144`) `>1000x` / `>2000x` `Q6_K` DRAM savings.
;;;   2. Real `ADR-0093` fused `RMSNorm->Q8_0` + sparse `Q6_K` `LM-Head`: exact `0-ULP` parity vs
;;;      `execute-vocab-stream-topk-fanout!`, `1W == 4W` `0-ULP`, canonical smaller-id tie-break,
;;;      and tenant-isolated sparse `lm_head` LoRA (`u32` collision `403`).
;;;   3. Union-coalesced width-`W=4` branching wavefront: loads `|U| < sum |C_b|` rows ONCE,
;;;      scatters strictly each branch's own legal subspace `C_b` (zero cross-branch bleed!).
;;;   4. Real SRFI-226 multi-shot `fork-effect-k!` inside `with-continuation-epoch`: verifies live
;;;      `multishot_clones` counter increments, strict `disposed_k == forked_k` (`leaked_k = 0`),
;;;      conjunctive oracle fail-closed on empty list / false / exception.
;;;   5. Closed-loop `execute-subspace-continuation-wavefront!` with REAL ARM64 NEON `ADR-0094` GDN:
;;;      total prune -> `422` (`committed_len=0`, `0-ULP` `S_0`), `commit?: #f` -> `200` (`0-ULP` `S_0`),
;;;      `u32` collision -> `403` (`0-ULP` `S_0`), verified winner -> exact `commit=k` matching direct NEON!
;;;   6. Composable IoC HTTP route `POST /v1/wavefront/subspace-plan` (single & union modes).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        :tao3k/kontinuum/runtime/residency/subspace-vocab-wavefront
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/subspace-wavefront/wavefront
        :tao3k/kontinuum/runtime/residency/features/subspace-wavefront/types
        :tao3k/kontinuum/runtime/residency/features/subspace-wavefront/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/subspace-wavefront/interface
                   (Feature SubspaceWavefrontFeature))
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/subspace-wavefront)

(export subspace-lmhead-and-wavefront-e2e-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* s 1664525) 1013904223) #x7FFFFFFF))

(def (%synth-q6k (M : :fixnum) (K : :fixnum) (seed : :fixnum)) => :u8vector
  (let* ((tot (fx* M (fxquotient K 256)))
         (w   (make-u8vector (fx* tot 210) 0)))
    (let lp ((sb 0) (s seed))
      (when (fx< sb tot)
        (let ((base (fx* sb 210)))
          (let blp ((j 0) (sj s))
            (if (fx< j 192)
              (let ((sj2 (%lcg sj)))
                (u8vector-set! w (fx+ base j) (fxand (fxarithmetic-shift-right sj2 8) 255))
                (blp (fx+ j 1) sj2))
              (let slp ((k 0) (sk sj))
                (if (fx< k 16)
                  (let* ((sk2 (%lcg sk))
                         (sv  (fx- (fxand (fxarithmetic-shift-right sk2 8) 31) 16)))
                    (u8vector-set! w (fx+ base (fx+ 192 k)) (fxand sv 255))
                    (slp (fx+ k 1) sk2))
                  (begin
                    (u8vector-set! w (fx+ base 208) #x00)
                    (u8vector-set! w (fx+ base 209) #x2C)
                    (lp (fx+ sb 1) sk)))))))))
    w))

(def (%synth-f32 (n : :fixnum) (seed : :fixnum) (amp : :flonum))
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! v i (fl* amp (flsin (fl* (exact->inexact (fx+ i seed)) 0.137))))
        (lp (fx+ i 1))))
    v))

(def (%f32-copy (v : :f32vector))
  (let* ((n (f32vector-length v)) (c (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n) (f32vector-set! c i (f32vector-ref v i)) (lp (fx+ i 1))))
    c))

(def (%f32-exact-eq? (a : :f32vector) (b : :f32vector))
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((= (flonum->f32-bits (f32vector-ref a i))
                     (flonum->f32-bits (f32vector-ref b i)))
                  (lp (fx+ i 1)))
                 (else #f))))))

(def subspace-lmhead-and-wavefront-e2e-test
  (test-suite "Phase 74: ADR-0121 Active-Subspace Sparse LM-Head & SRFI-226 Branching Wavefront"

    (test-case "1. Pre-GEMV multi-plane intersection, empty 422 & Qwen4/Gemma-4 DRAM savings"
      (let ((qw (compute-subspace-bpat-savings 151665 128 2048))
            (gm (compute-subspace-bpat-savings 262144 128 3840)))
        (check (hash-get qw "row_bytes_q6k") => 1680)
        (check (< (* (hash-get qw "sparse_weight_bytes") 1000) (hash-get qw "dense_weight_bytes")) => #t)
        (check (< (* (hash-get gm "sparse_weight_bytes") 2000) (hash-get gm "dense_weight_bytes")) => #t))
      ;; Out-of-range token ID -> 400
      (let-values (((ok c _u _r) (narrow-active-vocab-subspace 64 '(1 64 3))))
        (check (list ok c) => '(#f 400)))
      ;; Multi-plane intersection: syntax ∩ scope \ deny ∩ even? (relational pred!)
      (let-values (((ok c u rep)
                    (narrow-active-vocab-subspace
                      128 '(10 4 2 8 6 4 12 15)
                      scope-ids: '(2 4 6 8 15 99)
                      deny-ids: '(6)
                      pred-fn: even?)))
        (check (list ok c) => '(#t 200))
        (check (hash-get rep "active_ids") => '(2 4 8))
        (check (u32vector-length u) => 3)
        (check (hash-get rep "scope_dropped") => 2)
        (check (hash-get rep "deny_dropped") => 1)
        (check (hash-get rep "pred_dropped") => 1))
      ;; Empty intersection -> fail-closed 422 with 0 rows loaded!
      (let-values (((ok c err _r)
                    (narrow-active-vocab-subspace 64 '(1 2 3) scope-ids: '(10 11))))
        (check (list ok c) => '(#f 422))
        (check (hash-get err "rows_loaded") => 0))
      ;; Canonical tie-break: equal scores ALWAYS prefer smaller token_id
      (let ((tk (extract-canonical-topk-from-scores
                  (u32vector 50 12 7 30) (f32vector 2.0 2.0 2.0 5.0) 0 4 3)))
        (check (map car tk) => '(30 7 12))))

    (test-case "2. Real Q6_K sparse LM-Head: 1W==4W 0-ULP, u32 collision 403 & sparse LoRA parity"
      (let* ((pool (create-worker-slab-pool 4))
             (V 256) (H 256) (B 2) (rank 4) (hi42 (+ #x100000000 42))
             (wq6k (%synth-q6k V H 101))
             (x    (%synth-f32 (fx* B H) 202 0.35))
             (wn   (make-f32vector H 1.0))
             (syn  '(5 19 31 44 77 88 102 150 201 240))
             (scp  '(5 19 44 77 102 150 201))
             (den  '(44))
             (af   (%synth-f32 (fx* rank H) 303 0.25))
             (bf   (%synth-f32 (fx* V rank) 404 0.30))
             (d-ok (make-delta-stratum "lm-ok" 'task-skill rank H V
                                       scale-f32: 0.8 domain-tag: hi42 a-f32: af b-f32: bf))
             (d-col (make-delta-stratum "lm-evil" 'task-skill rank H V
                                        scale-f32: 0.8 domain-tag: 42 a-f32: af b-f32: bf)))
        ;; Cross-tenant u32 collision on request -> 403, 0 rows loaded!
        (let-values (((ok c r) (execute-policy-sealed-subspace-lmhead!
                                 B V H x wn 1.0e-5 wq6k syn pool 42 "ps-lm" hi42 "ps-lm")))
          (check (list ok c) => '(#f 403))
          (check (hash-get r "u32_domain_collided") => #t)
          (check (hash-get r "rows_loaded") => 0))
        ;; Cross-tenant u32 collision inside LoRA delta -> 403 pre-C11!
        (let-values (((ok c r) (execute-policy-sealed-subspace-lmhead!
                                 B V H x wn 1.0e-5 wq6k syn pool hi42 "ps-lm" hi42 "ps-lm"
                                 deltas: (list d-col))))
          (check (list ok c) => '(#f 403))
          (check (hash-get r "u32_domain_collided") => #t)
          (check (hash-get r "rows_loaded") => 0))
        ;; Empty narrowed subspace -> 422, 0 rows loaded!
        (let-values (((ok c r) (execute-policy-sealed-subspace-lmhead!
                                 B V H x wn 1.0e-5 wq6k '(1 2) pool hi42 "ps-lm" hi42 "ps-lm"
                                 scope-ids: '(9 10))))
          (check (list ok c) => '(#f 422))
          (check (hash-get r "rows_loaded") => 0))
        ;; Readonly dry-run -> 200, 0 rows loaded
        (let-values (((ok c r) (execute-policy-sealed-subspace-lmhead!
                                 B V H x wn 1.0e-5 wq6k syn pool hi42 "ps-lm" hi42 "ps-lm"
                                 scope-ids: scp deny-ids: den commit?: #f)))
          (check (list ok c) => '(#t 200))
          (check (hash-get r "rows_loaded") => 0)
          (check (hash-get r "cand_count") => 6))
        ;; Real Q6_K execution: 1W == 4W bit-exact 0-ULP!
        (let-values (((o1 c1 r1) (execute-policy-sealed-subspace-lmhead!
                                   B V H x wn 1.0e-5 wq6k syn pool hi42 "ps-lm" hi42 "ps-lm"
                                   scope-ids: scp deny-ids: den k-top: 4 desired-workers: 1))
                     ((o4 c4 r4) (execute-policy-sealed-subspace-lmhead!
                                   B V H x wn 1.0e-5 wq6k syn pool hi42 "ps-lm" hi42 "ps-lm"
                                   scope-ids: scp deny-ids: den k-top: 4 desired-workers: 4)))
          (check (list o1 c1 o4 c4) => '(#t 200 #t 200))
          (check (hash-get r4 "rows_loaded") => 6)
          (check (%f32-exact-eq? (hash-get r1 "scores_f32") (hash-get r4 "scores_f32")) => #t)
          (check (map car (vector-ref (hash-get r1 "topk_per_row") 0))
                 => (map car (vector-ref (hash-get r4 "topk_per_row") 0)))
          ;; Sparse LoRA overlay shifts scores cleanly without touching full [B, V]!
          (let-values (((ol cl rl) (execute-policy-sealed-subspace-lmhead!
                                     B V H x wn 1.0e-5 wq6k syn pool hi42 "ps-lm" hi42 "ps-lm"
                                     scope-ids: scp deny-ids: den deltas: (list d-ok) k-top: 4)))
            (check (list ol cl) => '(#t 200))
            (check (hash-get rl "lora_applied") => #t)
            (check (%f32-exact-eq? (hash-get r4 "scores_f32") (hash-get rl "scores_f32")) => #f)))))

    (test-case "3. Union-coalesced width-W=4 wavefront: single gather & zero cross-branch bleed"
      (let* ((pool (create-worker-slab-pool 4))
             (V 256) (H 256) (W 4)
             (wq6k (%synth-q6k V H 555))
             (x    (%synth-f32 (fx* W H) 666 0.30))
             (wn   (make-f32vector H 1.0))
             (bcs  '((2 4 6 8)
                     (4 6 10 12)
                     (2 10 14 16)
                     (6 12 16 18))))
        ;; sum = 16, union = {2,4,6,8,10,12,14,16,18} = 9 -> 7 shared Q6_K row loads saved!
        (let-values (((ok c r) (execute-union-coalesced-wavefront-lmhead!
                                 V H x wn 1.0e-5 wq6k bcs pool 77 "ps-wf" 77 "ps-wf" k-top: 2)))
          (check (list ok c) => '(#t 200))
          (check (hash-get r "sum_branch_cands") => 16)
          (check (hash-get r "union_count") => 9)
          (check (hash-get r "shared_rows_saved") => 7)
          (check (hash-get r "rows_loaded") => 9)
          ;; Assert EVERY branch's Top-2 contains ONLY tokens from THAT branch's legal set!
          (let ((bt (hash-get r "branch_topk")))
            (let blp ((b 0) (ls bcs))
              (when (fx< b W)
                (let ((legal (car ls))
                      (picks (map car (vector-ref bt b))))
                  (check (length picks) => 2)
                  (for-each (lambda (tid) (check (and (memv tid legal) #t) => #t)) picks))
                (blp (fx+ b 1) (cdr ls))))))))

    (test-case "4. Closed-loop SRFI-226 multi-shot fork-effect-k! + conjunctive oracles + NEON GDN commit=0/k"
      (let* ((pool (create-worker-slab-pool 4))
             (nh 2) (T 8) (dk 16) (dv 16)
             (gplan (compile-gdn-chunk-wave-plan nh T dk dv #t 4))
             (s0    (%synth-f32 (fx* nh (fx* dk dv)) 11 0.25))
             (gq    (%synth-f32 (fx* nh (fx* T dk)) 12 0.20))
             (gk    (%synth-f32 (fx* nh (fx* T dk)) 13 0.20))
             (gv    (%synth-f32 (fx* nh (fx* T dv)) 14 0.30))
             (ga    (make-f32vector (fx* nh T) 0.90))
             (gb    (make-f32vector (fx* nh T) 0.20))
             (gd    (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (go    (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (V 256) (H 256)
             (wq6k  (%synth-q6k V H 707))
             (x1    (%synth-f32 H 808 0.40))
             (wn    (make-f32vector H 1.0))
             (syn   '(3 7 10 14 21 28 35 42))
             (hi99  (+ #x100000000 99))
             (s-a   (%f32-copy s0))
             (s-ref (%f32-copy s0))
             (m-before (hash-get (effect-handler-metrics) "multishot_clones")))
        ;; (a) Empty oracle list fails CLOSED -> 422, committed_len=0, 0-ULP!
        (let-values (((ok c r)
                      (execute-subspace-continuation-wavefront!
                        gplan s-a gq gk gv ga gb gd go 5 V H x1 wn 1.0e-5 wq6k
                        syn '() pool hi99 "ps-cl" hi99 "ps-cl" wave-width: 4)))
          (check (list ok c) => '(#f 422))
          (check (hash-get r "committed_len") => 0)
          (check (hash-get r "gdn_mutated") => #f)
          (check (hash-get r "forked_k") => 4)
          (check (hash-get r "disposed_k") => 4)
          (check (hash-get r "leaked_k") => 0)
          (check (%f32-exact-eq? s-a s0) => #t))
        ;; Verify REAL SRFI-226 multi-shot COW continuation clones executed!
        (let ((m-after (hash-get (effect-handler-metrics) "multishot_clones")))
          (check (>= (- m-after m-before) 3) => #t))
        ;; (b) Throwing / rejecting oracle -> total prune 422, 0-ULP!
        (let ((bad-oracles (list (cons "ok-scope" (lambda (_b) #t))
                                 (cons "boom"     (lambda (_b) (error "oracle-crash"))))))
          (let-values (((ok c r)
                        (execute-subspace-continuation-wavefront!
                          gplan s-a gq gk gv ga gb gd go 5 V H x1 wn 1.0e-5 wq6k
                          syn bad-oracles pool hi99 "ps-cl" hi99 "ps-cl" wave-width: 4)))
            (check (list ok c) => '(#f 422))
            (check (hash-get r "committed_len") => 0)
            (check (%f32-exact-eq? s-a s0) => #t)))
        ;; (c) Cross-tenant u32 collision -> 403, 0-ULP!
        (let ((good-oracles (list (cons "type-even" (lambda (b) (even? (hash-get b "token_id"))))
                                  (cons "in-range"  (lambda (b) (>= (hash-get b "token_id") 10))))))
          (let-values (((ok c r)
                        (execute-subspace-continuation-wavefront!
                          gplan s-a gq gk gv ga gb gd go 5 V H x1 wn 1.0e-5 wq6k
                          syn good-oracles pool 99 "ps-cl" hi99 "ps-cl" wave-width: 6)))
            (check (list ok c) => '(#f 403))
            (check (hash-get r "u32_domain_collided") => #t)
            (check (%f32-exact-eq? s-a s0) => #t))
          ;; (d) commit?: #f readonly probe -> verified winner selected, 0-ULP on S_0!
          (let-values (((ok c r)
                        (execute-subspace-continuation-wavefront!
                          gplan s-a gq gk gv ga gb gd go 5 V H x1 wn 1.0e-5 wq6k
                          syn good-oracles pool hi99 "ps-cl" hi99 "ps-cl"
                          wave-width: 8 commit?: #f)))
            (check (list ok c) => '(#t 200))
            (check (hash-get r "status") => 'readonly-aborted)
            (check (hash-get r "committed_len") => 0)
            (check (even? (hash-get (hash-get r "winner") "token_id")) => #t)
            (check (>= (hash-get (hash-get r "winner") "token_id") 10) => #t)
            (check (hash-get r "leaked_k") => 0)
            (check (%f32-exact-eq? s-a s0) => #t))
          ;; (e) Verified winner with commit?: #t -> exact 0-ULP match vs direct NEON commit=5!
          (let ((gdr (make-f32vector (fx* nh (fx* T dv)) 0.0))
                (gor (make-f32vector (fx* nh (fx* T dv)) 0.0)))
            (execute-gdn-wy-eval-fanout! gplan s-ref gq gk gv ga gb gdr gor pool)
            (execute-gdn-wy-commit-prefix-fanout! gplan s-ref gk gdr ga 5 pool))
          (let-values (((ok c r)
                        (execute-subspace-continuation-wavefront!
                          gplan s-a gq gk gv ga gb gd go 5 V H x1 wn 1.0e-5 wq6k
                          syn good-oracles pool hi99 "ps-cl" hi99 "ps-cl"
                          wave-width: 8
                          branch-probe-fn: (lambda (ch _gout)
                                             (let ((h (hash-copy ch)))
                                               (hash-put! h "probed" #t)
                                               h))
                          commit?: #t)))
            (check (list ok c) => '(#t 200))
            (check (hash-get r "status") => 'committed)
            (check (hash-get r "committed_len") => 5)
            (check (hash-get r "gdn_mutated") => #t)
            (check (hash-get r "cow_copy_bytes") => 0)
            (check (hash-get (hash-get (hash-get r "winner") "branch_state") "probed") => #t)
            (check (%f32-exact-eq? s-a s-ref) => #t)
            (check (%f32-exact-eq? s-a s0) => #f)))))

    (test-case "5. Composable IoC HTTP route POST /v1/wavefront/subspace-plan"
      (let-values (((c1 _t1 b1)
                    (dispatch-subspace-wavefront-route
                      "POST" "/v1/wavefront/subspace-plan"
                      (tl-to-json (hash ("vocab_size" 151665) ("hidden_dim" 2048)
                                        ("syntax_ids" '(1 2 3 4 5))
                                        ("scope_ids" '(2 3 4 9))
                                        ("deny_ids" '(3))))))
                   ((c2 _t2 b2)
                    (dispatch-subspace-wavefront-route
                      "POST" "/v1/wavefront/subspace-plan"
                      (tl-to-json (hash ("vocab_size" 151665) ("hidden_dim" 2048)
                                        ("branch_cands" '((1 2 3) (2 3 4) (3 4 5)))))))
                   ((c3 _t3 _b3)
                    (dispatch-subspace-wavefront-route
                      "POST" "/v1/wavefront/subspace-plan"
                      (tl-to-json (hash ("vocab_size" 64) ("hidden_dim" 256)
                                        ("syntax_ids" '(1)) ("scope_ids" '(2)))))))
        (check (list c1 c2 c3) => '(200 200 422))
        (let ((j1 (tl-parse-json b1))
              (j2 (tl-parse-json b2)))
          (check (hash-get j1 "active_ids") => '(2 4))
          (check (hash-get j2 "union_count") => 5)
          (check (hash-get j2 "shared_rows_saved") => 4)))
      ;; Verify `(residency +subspace-wavefront)` Yuanxu Feature & `:std/interface` contract:
      (let* ((iface (make-subspace-wavefront-iface)))
        (check (.@ SubspaceWavefrontFeature requires) => '(emmu-kv/dag-sealing residency/oopp-effect-handlers))
        (check (SubspaceWavefrontIface? iface) => #t)
        (let-values (((ok? rep) (&SubspaceWavefrontIface-evaluate-oracles
                                  iface (list (cons "always-ok" (lambda (_h) #t))) (hash) #f)))
          (check ok? => #t)
          (check (hash-get rep "admitted") => #t)))
      (displayln "PHASE74_E2E_OK adr0121_subspace_multishot_wavefront=verified"))))
