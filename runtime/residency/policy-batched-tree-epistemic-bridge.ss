;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Policy-Sealed ADR-0108 8Q SMMLA Shared-KV Tree GQA, Multi-Request Batched Q8 GDN &
;;; REQ-EMMU-62..63 Epistemic Shared-Only Bypass (K=0) / ExFold-2 Wave Bridge
;;; (`runtime/residency/policy-batched-tree-epistemic-bridge.ss`).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;; Unifies two upstream real-hardware capabilities under collision-immune 64-bit
;;; `(domain_tag, policy_seal)` contracts:
;;;   1. `ADR-0108` (`runtime/emmu-kv/batched-tree-emmu.ss`):
;;;        - `execute-policy-sealed-batched-tree-8q-gqa!`: checks every request's exact
;;;          64-bit `(domain_tag, policy_seal)` BEFORE constructing C11 `u32` domains
;;;          (blocks `d` vs `d + k * 2^32` aliasing with `403`, `out_mutated: #f`),
;;;          validates RT-1 sink/local anchor immunity (`422`), supports `commit?: #f`
;;;          `0-ULP` readonly abort, and dispatches the real 8Q SMMLA kernel (`1W == 8W`).
;;;        - `execute-policy-sealed-batched-tree-gdn!`: same 64-bit collision-immune
;;;          guard over `B-req` requests + optional `ATTN-2` DFS-interval visibility check
;;;          + `commit?: #f` `0-ULP` abort + real batched `Q8_0` I8MM `8x2` GDN kernel.
;;;   2. `REQ-EMMU-62..63` (`runtime/{oopp-prefill,epistemic-attention}/objects.ss`):
;;;        - `plan-policy-sealed-epistemic-bypass-wave`: spine-immune `K=0` Shared-Only
;;;          bypass, strict `Audit-0ULP` override (`bypass-tau-bps = 0`, `tau-fold-bps = 0`),
;;;          fanin-bounded hot-set ExFold-2 cold-tail consolidation (`max_fanin <= 8`),
;;;          and 8-octant monotone OOPP-2 adaptive survival summary.

(import (only-in :clan/poo/object .@ .cc)
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu-kv/spec-tree-verify
        :tao3k/kontinuum/runtime/emmu-kv/batched-tree-emmu
        :tao3k/kontinuum/runtime/oopp-prefill/objects
        :tao3k/kontinuum/runtime/epistemic-attention/objects
        :tao3k/kontinuum/runtime/residency/policy-spec-tree-bridge)

(export verify-batched-tree-policy-bindings
        verify-kv-anchor-tier-immunity
        execute-policy-sealed-batched-tree-8q-gqa!
        execute-policy-sealed-batched-tree-gdn!
        plan-policy-sealed-epistemic-bypass-wave)

(def (%valid-domain-seal? dtag pseal) => :boolean
  (and (integer? dtag) (> dtag 0)
       (string? pseal) (> (string-length pseal) 0)))

(def (%u32-low (n : :integer)) => :integer
  (bitwise-and n #xFFFFFFFF))

(def (%c11-nonzero-u32 (dtag : :integer))
  (let ((lo (%u32-low dtag)))
    (if (= lo 0) 1 lo)))

;; Validate `count` exact 64-bit `(domain_tag, policy_seal)` pairs against
;; `(expected-domain, expected-policy-seal)`. Catches silent `uint32_t` aliasing
;; (`d` vs `d + k * 2^32`, `k >= 1`) BEFORE any C11 `u32vector` buffer is passed.
;; Returns `(values ok? code report-hash)`.
(def (verify-batched-tree-policy-bindings (count : :fixnum)
                                          req-domains-64
                                          req-policy-seals
                                          expected-domain
                                          expected-policy-seal)
  (cond
   ((or (fx<= count 0)
        (not (%valid-domain-seal? expected-domain expected-policy-seal))
        (not (vector? req-domains-64))
        (not (vector? req-policy-seals))
        (not (fx= (vector-length req-domains-64) count))
        (not (fx= (vector-length req-policy-seals) count)))
    (values #f 400 (hash ("error" "invalid-batched-policy-bindings")
                         ("expected_count" count))))
   (else
    (let ((exp-u32 (%c11-nonzero-u32 expected-domain)))
      (let lp ((i 0))
        (if (fx>= i count)
          (values #t 200 (hash ("verified_count" count)
                               ("domain_tag"     expected-domain)
                               ("policy_seal"    expected-policy-seal)
                               ("c11_domain_u32" exp-u32)))
          (let ((rd (vector-ref req-domains-64 i))
                (rs (vector-ref req-policy-seals i)))
            (cond
             ((not (%valid-domain-seal? rd rs))
              (values #f 400 (hash ("error"          "invalid-request-domain-or-seal")
                                   ("rejected_index" i))))
             ((or (not (= rd expected-domain))
                  (not (string=? rs expected-policy-seal)))
              (let ((u32-col (and (not (= rd expected-domain))
                                  (= (%c11-nonzero-u32 rd) exp-u32))))
                (values #f 403 (hash ("error"               "batched-policy-or-tenant-mismatch")
                                     ("rejected_index"      i)
                                     ("u32_domain_collided" u32-col)
                                     ("c11_req_u32"         (%c11-nonzero-u32 rd))
                                     ("c11_exp_u32"         exp-u32)))))
             (else (lp (fx+ i 1)))))))))))

;; RT-1 fail-closed check: every KV head's sink blocks `[0, n-sink)` and local tail
;; blocks `[n-blocks - n-local, n-blocks)` MUST remain `Q8_HOT (0)`, and every tier
;; byte MUST be in `{0, 1}`. Returns `(values ok? bad-kh bad-blk bad-tier)`.
(def (verify-kv-anchor-tier-immunity (btier : :u8vector)
                                     (n-kv-heads : :fixnum)
                                     (n-blocks : :fixnum)
                                     (n-sink : :fixnum)
                                     (n-local : :fixnum))
  (let ((need (fx* n-kv-heads n-blocks)))
    (if (or (fx<= n-kv-heads 0) (fx<= n-blocks 0)
            (fx< n-sink 0) (fx< n-local 0)
            (fx< (u8vector-length btier) need))
      (values #f -1 -1 -1)
      (let kh-lp ((kh 0))
        (if (fx>= kh n-kv-heads)
          (values #t -1 -1 0)
          (let b-lp ((b 0))
            (if (fx>= b n-blocks)
              (kh-lp (fx+ kh 1))
              (let* ((tr   (u8vector-ref btier (fx+ (fx* kh n-blocks) b)))
                     (pin? (or (fx< b n-sink) (fx>= (fx+ b n-local) n-blocks))))
                (cond
                 ((fx> tr +emmu-kv-tier-q4-warm+) (values #f kh b tr))
                 ((and pin? (not (fx= tr +emmu-kv-tier-q8-hot+))) (values #f kh b tr))
                 (else (b-lp (fx+ b 1))))))))))))

;; Policy-sealed `ADR-0108` 8-Query SMMLA Shared-KV Speculative Tree GQA executor.
;; Returns `(values ok? status-code report-hash)`.
;; Zero mutation (`out_mutated: #f`, `kernel_calls: 0`) on `400`/`403`/`422`/`503` or `commit?: #f`.
(def (execute-policy-sealed-batched-tree-8q-gqa!
       (B : :fixnum) (n-q-heads : :fixnum) (n-kv-heads : :fixnum)
       (n-blocks : :fixnum) (blk-tokens : :fixnum) (head-dim : :fixnum)
       (n-sink : :fixnum) (n-local : :fixnum) (threshold : :flonum)
       (q-batch : :f32vector)
       (k-min : :u16vector) (k-max : :u16vector)
       (bdom : :u32vector) (bseq : :u32vector) (btier : :u8vector)
       (k8 : :u8vector) (k8s : :f32vector)
       (v8 : :u8vector) (v8s : :f32vector)
       (k4 : :u8vector) (k4s : :f32vector)
       (v4 : :u8vector) (v4s : :f32vector)
       (out-batch : :f32vector)
       (kept-out :? :u32vector)
       (slab-pool : worker-slab-pool)
       req-domains-64 req-policy-seals
       expected-domain expected-policy-seal
       desired-workers: (desired-w 0)
       commit?: (commit? #t))
  (let-values (((bok? bcode brep)
                (verify-batched-tree-policy-bindings
                  B req-domains-64 req-policy-seals expected-domain expected-policy-seal)))
    (if (not bok?)
      (begin
        (hash-put! brep "kernel_calls" 0)
        (hash-put! brep "out_mutated" #f)
        (values #f bcode brep))
      (if (not (and (fx>= B 1) (fx<= B 64)
                    (fx>= n-q-heads 1) (fx>= n-kv-heads 1)
                    (fx= (fxmodulo n-q-heads n-kv-heads) 0)
                    (fx>= n-blocks 1) (fx<= n-blocks 1024)
                    (fx>= blk-tokens 2) (fx= (fxand blk-tokens 1) 0)
                    (fx>= head-dim 16) (fx<= head-dim 256)
                    (fx= (fxand head-dim 15) 0)
                    (fx>= (f32vector-length q-batch) (fx* B (fx* n-q-heads head-dim)))
                    (fx>= (f32vector-length out-batch) (fx* B (fx* n-q-heads head-dim)))))
        (values #f 400 (hash ("error"        "invalid-batched-tree-gqa-dimensions")
                             ("kernel_calls" 0)
                             ("out_mutated"  #f)))
        (let-values (((aok? bkh bblk btr)
                      (verify-kv-anchor-tier-immunity btier n-kv-heads n-blocks n-sink n-local)))
          (if (not aok?)
            (values #f 422 (hash ("error"         "anchor-tier-downgrade-rejected")
                                 ("bad_kv_head"   bkh)
                                 ("bad_block"     bblk)
                                 ("bad_tier"      btr)
                                 ("kernel_calls"  0)
                                 ("out_mutated"   #f)))
            (let ((dom32 (hash-get brep "c11_domain_u32")))
              (cond
               ((not commit?)
                (values #t 200 (hash ("status"         'readonly-aborted)
                                     ("batch_size"     B)
                                     ("n_q_heads"      n-q-heads)
                                     ("n_kv_heads"     n-kv-heads)
                                     ("n_blocks"       n-blocks)
                                     ("domain_tag"     expected-domain)
                                     ("policy_seal"    expected-policy-seal)
                                     ("c11_domain_u32" dom32)
                                     ("committed"      #f)
                                     ("slices"         0)
                                     ("kernel_calls"   0)
                                     ("out_mutated"    #f))))
               ((not (emmu-has-batched-tree-8q-smmla?))
                (values #f 503 (hash ("error"        "batched-tree-8q-smmla-unavailable")
                                     ("kernel_calls" 0)
                                     ("out_mutated"  #f))))
               (else
                (let* ((rdoms-u32 (make-u32vector B dom32))
                       (plan (compile-emmu-batched-tree-gqa-plan
                               B n-q-heads n-kv-heads n-blocks blk-tokens head-dim
                               dom32 n-sink n-local threshold desired-w))
                       (slices (execute-emmu-batched-tree-8q-gqa-fanout!
                                 plan q-batch k-min k-max bdom bseq btier
                                 k8 k8s v8 v8s k4 k4s v4 v4s
                                 rdoms-u32 out-batch kept-out slab-pool)))
                  (values #t 200 (hash ("status"         'executed)
                                       ("batch_size"     B)
                                       ("n_q_heads"      n-q-heads)
                                       ("n_kv_heads"     n-kv-heads)
                                       ("n_blocks"       n-blocks)
                                       ("domain_tag"     expected-domain)
                                       ("policy_seal"    expected-policy-seal)
                                       ("c11_domain_u32"  dom32)
                                       ("desired_workers" desired-w)
                                       ("committed"       #t)
                                       ("slices"         slices)
                                       ("kernel_calls"   1)
                                       ("out_mutated"    #t)))))))))))))

;; Policy-sealed `ADR-0108` Multi-Request Batched `Q8_0` I8MM `8x2` GDN executor.
;; Returns `(values ok? status-code report-hash)`.
;; Optionally cross-checks `ATTN-2` DFS-interval visibility equivalence (`verify-attn2?: #t`).
(def (execute-policy-sealed-batched-tree-gdn!
       (b-req : :fixnum) (n-heads : :fixnum) (k-tree : :fixnum)
       (dk : :fixnum) (dv : :fixnum)
       (topo : emmu-spec-tree-topology)
       (state-i8-all : :u8vector) (state-scales-all : :f32vector)
       (q-all : :f32vector) (k-all : :f32vector) (v-all : :f32vector)
       (alpha-all : :f32vector) (beta-all : :f32vector)
       (out-all : :f32vector)
       (slab-pool : worker-slab-pool)
       req-domains-64 req-policy-seals
       expected-domain expected-policy-seal
       verify-attn2?: (verify-attn2? #t)
       dusa-masks: (dusa #f)
       desired-workers: (desired-w 0)
       commit?: (commit? #t))
  (let-values (((bok? bcode brep)
                (verify-batched-tree-policy-bindings
                  b-req req-domains-64 req-policy-seals expected-domain expected-policy-seal)))
    (if (not bok?)
      (begin
        (hash-put! brep "kernel_calls" 0)
        (hash-put! brep "out_mutated" #f)
        (values #f bcode brep))
      (let* ((bh   (fx* b-req n-heads))
             (q-sz (fx* bh (fx* k-tree dk)))
             (v-sz (fx* bh (fx* k-tree dv))))
        (if (not (and (fx>= b-req 1) (fx<= b-req 64)
                      (fx>= n-heads 1)
                      (fx>= k-tree 1) (fx<= k-tree 16)
                      (fx= (emmu-spec-tree-topology-k topo) k-tree)
                      (fx>= dk 8) (fx<= dk 256) (fx= (fxand dk 7) 0)
                      (fx>= dv 2) (fx<= dv 256) (fx= (fxand dv 1) 0)
                      (fx>= (u8vector-length state-i8-all) (fx* bh (fx* dv dk)))
                      (fx>= (f32vector-length state-scales-all) (fx* bh dv))
                      (fx>= (f32vector-length q-all) q-sz)
                      (fx>= (f32vector-length k-all) q-sz)
                      (fx>= (f32vector-length v-all) v-sz)
                      (fx>= (f32vector-length out-all) v-sz)))
          (values #f 400 (hash ("error"        "invalid-batched-tree-gdn-dimensions")
                               ("kernel_calls" 0)
                               ("out_mutated"  #f)))
          (let ((a2 (and verify-attn2?
                         (verify-spec-tree-attn2-equivalence topo dusa-masks: dusa))))
            (if (and a2 (not (hash-get a2 "ok")))
              (values #f 422 (hash ("error"        "attn2-predicate-mismatch")
                                   ("attn2_equiv"  a2)
                                   ("kernel_calls" 0)
                                   ("out_mutated"  #f)))
              (let ((dom32 (hash-get brep "c11_domain_u32")))
                (cond
                 ((not commit?)
                  (values #t 200 (hash ("status"         'readonly-aborted)
                                       ("b_req"          b-req)
                                       ("n_heads"        n-heads)
                                       ("k_tree"         k-tree)
                                       ("domain_tag"     expected-domain)
                                       ("policy_seal"    expected-policy-seal)
                                       ("c11_domain_u32" dom32)
                                       ("committed"      #f)
                                       ("slices"         0)
                                       ("kernel_calls"   0)
                                       ("out_mutated"    #f)
                                       ("attn2_equiv"    a2))))
                 ((not (emmu-has-batched-tree-8q-smmla?))
                  (values #f 503 (hash ("error"        "batched-tree-q8-gdn-unavailable")
                                       ("kernel_calls" 0)
                                       ("out_mutated"  #f))))
                 (else
                  (let* ((rdoms-u32 (make-u32vector b-req dom32))
                         (plan (compile-emmu-batched-tree-gdn-plan
                                 b-req n-heads k-tree dk dv dom32 desired-w))
                         (slices (execute-emmu-batched-tree-gdn-fanout!
                                   plan topo state-i8-all state-scales-all
                                   q-all k-all v-all alpha-all beta-all
                                   rdoms-u32 out-all slab-pool)))
                    (values #t 200 (hash ("status"         'executed)
                                         ("b_req"          b-req)
                                         ("n_heads"        n-heads)
                                         ("k_tree"         k-tree)
                                         ("domain_tag"     expected-domain)
                                         ("policy_seal"    expected-policy-seal)
                                         ("c11_domain_u32"  dom32)
                                         ("desired_workers" desired-w)
                                         ("committed"       #t)
                                         ("slices"         slices)
                                         ("kernel_calls"   1)
                                         ("out_mutated"    #t)
                                         ("attn2_equiv"    a2))))))))))))))

;; Policy-sealed `REQ-EMMU-62..63` Epistemic Shared-Only Bypass (`K_eff = 0`) &
;; Wave-Local Hot-Set ExFold-2 Cold-Tail Consolidation Planner.
;; Each element of `cold-candidates` is a 6-element list:
;;   `(src-expert dst-hot-expert src-count src-prot-count dst-hot-count loss-bps)`.
;; Guarantees:
;;   - Collision-immune `(domain_tag, policy_seal)` gate (`403` before planning).
;;   - `audit-0ulp?: #t` forces `bypass-tau-bps = 0` AND `tau-fold-bps = 0`
;;     (`bypassed_count == 0`, `folded_count == 0`, exact bit-identical L0 routing).
;;   - Protected spine tokens NEVER bypass (`spine_bypassed_count == 0`, `k >= 1`).
;;   - Greedy ExFold-2 tracks per-hot-expert `fanin-used` so `fanin-used <= max-fanin <= 8`.
(def (plan-policy-sealed-epistemic-bypass-wave
       (token-surprisal-bps : :list)
       (protected-mask : :list)
       req-domain req-policy-seal
       expected-domain expected-policy-seal
       policy: (pol OoppEpistemicBypassPolicy.)
       audit-0ulp?: (audit-0ulp? #f)
       cold-candidates: (cands '())
       n-experts: (n-exp 64)
       cold-tail-max: (ct-max 2)
       min-hot-tokens: (mh-toks 6)
       tau-fold-bps: (tau-fold 500)
       max-fanin: (max-fi 4))
  (cond
   ((or (not (%valid-domain-seal? req-domain req-policy-seal))
        (not (%valid-domain-seal? expected-domain expected-policy-seal)))
    (values #f 400 (hash ("error" "invalid-domain-or-policy-seal"))))
   ((or (not (= req-domain expected-domain))
        (not (string=? req-policy-seal expected-policy-seal)))
    (let ((u32-col (and (not (= req-domain expected-domain))
                        (= (%c11-nonzero-u32 req-domain) (%c11-nonzero-u32 expected-domain)))))
      (values #f 403 (hash ("error"               "epistemic-wave-policy-or-tenant-mismatch")
                           ("u32_domain_collided" u32-col)))))
   ((not (fx= (length token-surprisal-bps) (length protected-mask)))
    (values #f 400 (hash ("error" "token-surprisal-and-mask-length-mismatch"))))
   ((or (not (fixnum? (.@ pol k-max))) (fx<= (.@ pol k-max) 0)
        (fx<= n-exp 0) (fx<= max-fi 0) (fx> max-fi 8))
    (values #f 400 (hash ("error" "invalid-epistemic-bypass-policy"))))
   (else
    (let* ((eff-pol  (if audit-0ulp? (.cc pol bypass-tau-bps: 0) pol))
           (eff-tau  (if audit-0ulp? 0 tau-fold))
           (n-toks   (length token-surprisal-bps))
           (ks-rev   '())
           (bypassed 0)
           (prot-cnt 0)
           (sp-byp   0)
           (base-k   0)
           (eff-k    0)
           (k-max    (.@ eff-pol k-max)))
      (let tlp ((ss token-surprisal-bps) (ps protected-mask))
        (when (pair? ss)
          (let* ((s     (car ss))
                 (prot? (and (car ps) #t))
                 (k     (select-epistemic-bypass-k prot? s eff-pol)))
            (set! ks-rev (cons k ks-rev))
            (set! base-k (fx+ base-k k-max))
            (set! eff-k  (fx+ eff-k k))
            (when prot?
              (set! prot-cnt (fx+ prot-cnt 1))
              (when (fx= k 0) (set! sp-byp (fx+ sp-byp 1))))
            (when (fx= k 0) (set! bypassed (fx+ bypassed 1)))
            (tlp (cdr ss) (cdr ps)))))
      (let* ((fanin-ht (make-hash-table-eq))
             (folded-rev '())
             (rej-cnt 0)
             (max-fi-used 0)
             (bad-cand? #f))
        (for-each
          (lambda (c)
            (if (not (and (list? c) (fx= (length c) 6)))
              (set! bad-cand? #t)
              (let* ((src   (list-ref c 0))
                     (dst   (list-ref c 1))
                     (scnt  (list-ref c 2))
                     (sprot (list-ref c 3))
                     (dcnt  (list-ref c 4))
                     (loss  (list-ref c 5))
                     (used  (or (hash-get fanin-ht dst) 0))
                     (elig? (hot-tail-exfold-eligible?
                              src dst n-exp scnt sprot ct-max
                              dcnt mh-toks loss eff-tau used max-fi)))
                (if elig?
                  (let ((nu (fx+ used 1)))
                    (hash-put! fanin-ht dst nu)
                    (when (fx> nu max-fi-used) (set! max-fi-used nu))
                    (set! folded-rev (cons (list src dst loss) folded-rev)))
                  (set! rej-cnt (fx+ rej-cnt 1))))))
          cands)
        (if bad-cand?
          (values #f 400 (hash ("error" "malformed-exfold-candidate")))
          (let* ((w-surp (compute-wave-epistemic-surprisal-bps token-surprisal-bps))
                 (surv   (compute-adaptive-survival-bps w-surp eff-pol))
                 (folded (reverse folded-rev)))
            (values #t 200
                    (hash ("domain_tag"            expected-domain)
                          ("policy_seal"           expected-policy-seal)
                          ("audit_0ulp"            (and audit-0ulp? #t))
                          ("effective_bypass_tau"  (.@ eff-pol bypass-tau-bps))
                          ("effective_fold_tau"    eff-tau)
                          ("n_tokens"              n-toks)
                          ("protected_tokens"      prot-cnt)
                          ("token_k_plan"          (reverse ks-rev))
                          ("bypassed_count"        bypassed)
                          ("spine_bypassed_count"  sp-byp)
                          ("spine_immune"          (fx= sp-byp 0))
                          ("baseline_sparse_pairs" base-k)
                          ("effective_sparse_pairs" eff-k)
                          ("saved_sparse_pairs"    (fx- base-k eff-k))
                          ("folded_edges"          folded)
                          ("folded_count"          (length folded))
                          ("rejected_fold_count"   rej-cnt)
                          ("max_fanin_used"        max-fi-used)
                          ("max_fanin_limit"       max-fi)
                          ("wave_surprisal_bps"    w-surp)
                          ("adaptive_survival_bps" surv)
                          ("hard_floor_bps"        (.@ eff-pol hard-floor-bps)))))))))))
