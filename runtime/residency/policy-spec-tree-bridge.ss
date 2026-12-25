;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Policy-Sealed ADR-0106 Multi-Token Speculative Tree & ATTN-2 Zero-Mask Bridge
;;; (`runtime/residency/policy-spec-tree-bridge.ss`, ADR-0097 x ADR-0099 x ADR-0106 x REQ-EMMU-57).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;; Unifies three independent runtime primitives under one collision-immune contract:
;;;   1. `runtime/emmu-kv/spec-tree-verify.ss` (`ADR-0106`): real C11 speculative draft tree
;;;      prefix verification (`K in [1, 16]`) + `Q8_0` ARM64 I8MM `8x2` GDN recurrence.
;;;   2. `runtime/epistemic-attention/objects.ss` (`REQ-EMMU-57`, `ATTN-2`): O(1) zero-mask
;;;      `IntensionalPredicateAttention.` over Euler-tour DFS intervals `[dfs-in, dfs-out]`
;;;      and 2-bit Dusa mutual-exclusion masks (`mask-matrix-bytes = 0`).
;;;   3. `runtime/residency/policy-merkle-prefix.ss` (`ADR-0099` x `ADR-0105`): collision-immune
;;;      `(domain_tag, policy_seal)` binding + `commit?: #f` zero-rollback readonly abort path
;;;      preserving `state-i8-u8` and `state-scales` literally bit-identically (`0-ULP`).

(import :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/spec-tree-verify
        :tao3k/kontinuum/runtime/epistemic-attention/objects
        :tao3k/kontinuum/runtime/residency/policy-merkle-prefix)

(export compute-spec-tree-dfs-intervals
        verify-spec-tree-attn2-equivalence
        execute-policy-sealed-gdn-q8-spec-tree!)

;; Compute tight closed Euler-tour DFS intervals `[dfs-in[u], dfs-out[u]]` in `[0, K - 1]`
;; from any valid topological `emmu-spec-tree-topology` (`parent[0] = 0`, `parent[i] < i`).
;; Guarantees: `k` is an ancestor of `q` (incl. `k = q`) iff
;;   `dfs-in[k] <= dfs-in[q]  AND  dfs-out[q] <= dfs-out[k]`.
;; Returns `(values dfs-in-u32 dfs-out-u32)`.
(def (compute-spec-tree-dfs-intervals (topo : emmu-spec-tree-topology))
  (using (t topo :- emmu-spec-tree-topology)
    (let* ((K        t.k)
           (par      t.parent)
           (children (make-vector K '()))
           (dfs-in   (make-u32vector K 0))
           (dfs-out  (make-u32vector K 0))
           (timer    0))
      (unless (and (fx>= K 1) (fx<= K +emmu-spec-max-tree-k+)
                   (fx= (u32vector-ref par 0) 0))
        (error "compute-spec-tree-dfs-intervals: invalid topology root or K" K))
      ;; Reverse scan inserts children in ascending node-index order.
      (let clp ((i (fx- K 1)))
        (when (fx>= i 1)
          (let ((p (u32vector-ref par i)))
            (unless (and (fx>= p 0) (fx< p i))
              (error "compute-spec-tree-dfs-intervals: non-topological parent" i p))
            (vector-set! children p (cons i (vector-ref children p))))
          (clp (fx- i 1))))
      (let visit ((u 0))
        (u32vector-set! dfs-in u timer)
        (set! timer (fx+ timer 1))
        (for-each visit (vector-ref children u))
        (u32vector-set! dfs-out u (fx- timer 1)))
      (values dfs-in dfs-out))))

;; Exhaustively verifies bit-for-bit equivalence across all `K * K` `(query, key)` pairs
;; between `ADR-0106`'s `u16` `ancestor-mask` bitmask and `REQ-EMMU-57`'s `ATTN-2`
;; zero-mask predicate (`intensional-token-visible?`), optionally combined with 2-bit
;; Dusa mutual-exclusion masks (`0..3`, zero-overhead conflict isolation).
(def (verify-spec-tree-attn2-equivalence (topo : emmu-spec-tree-topology)
                                         dusa-masks: (dusa #f))
  (using (t topo :- emmu-spec-tree-topology)
    (let ((K     t.k)
          (amask t.ancestor-mask))
      (when dusa
        (unless (and (u8vector? dusa) (fx= (u8vector-length dusa) K))
          (error "verify-spec-tree-attn2-equivalence: dusa-masks length mismatch" K))
        (let vlp ((i 0))
          (when (fx< i K)
            (let ((m (u8vector-ref dusa i)))
              (unless (and (fx>= m 0) (fx<= m 3))
                (error "verify-spec-tree-attn2-equivalence: invalid 2-bit dusa mask" i m)))
            (vlp (fx+ i 1)))))
      (let-values (((dfs-in dfs-out) (compute-spec-tree-dfs-intervals topo)))
        (let ((vis-cnt  0)
              (blk-cnt  0)
              (mismatch 0))
          (let qlp ((q 0))
            (when (fx< q K)
              (let ((qin  (u32vector-ref dfs-in q))
                    (qout (u32vector-ref dfs-out q))
                    (qm   (if dusa (u8vector-ref dusa q) 0))
                    (qanc (u16vector-ref amask q)))
                (let klp ((k 0))
                  (when (fx< k K)
                    (let* ((kin   (u32vector-ref dfs-in k))
                           (kout  (u32vector-ref dfs-out k))
                           (km    (if dusa (u8vector-ref dusa k) 0))
                           (anc?  (not (fx= (fxand qanc (fxarithmetic-shift-left 1 k)) 0)))
                           (d-ok? (fx= (fxand qm km) 0))
                           (exp?  (and anc? d-ok?))
                           (got?  (intensional-token-visible? qin qout qm kin kout km)))
                      (when (and anc? (not d-ok?))
                        (set! blk-cnt (fx+ blk-cnt 1)))
                      (when got?
                        (set! vis-cnt (fx+ vis-cnt 1)))
                      (unless (eq? exp? got?)
                        (set! mismatch (fx+ mismatch 1))))
                    (klp (fx+ k 1)))))
              (qlp (fx+ q 1))))
          (hash ("ok"                 (fx= mismatch 0))
                ("k"                  K)
                ("pairs_checked"      (fx* K K))
                ("visible_pairs"      vis-cnt)
                ("dusa_blocked_pairs" blk-cnt)
                ("mismatches"         mismatch)
                ("mask_matrix_bytes"  0)
                ("dfs_in"             dfs-in)
                ("dfs_out"            dfs-out)))))))

;; Execute policy-sealed, tenant-isolated `ADR-0106` speculative draft tree prefix
;; verification and real C11 `Q8_0` ARM64 I8MM `8x2` GDN recurrent execution.
;;
;; Fail-closed guarantees BEFORE invoking any C11 state-mutating kernel:
;;   1. Validates non-zero tenant domains and non-empty `policy_seal` strings.
;;   2. Enforces exact full-string `(domain_tag, policy_seal)` equality — strictly
;;      immune to `u32` effective-domain hash collisions (even if `domain-derive-fn`
;;      forces identical `u32` values, returns HTTP `403 'policy-or-tenant-mismatch`
;;      with `state_mutated: #f` and `u32_domain_collided: #t`!).
;;   3. Optionally verifies `ATTN-2` DFS-interval visibility equivalence (`verify-attn2?: #t`).
;;   4. When `commit?: #f` (e.g. SSE disconnect / SRFI-226 abort), passes `commit-len = 0`
;;      to `execute-emmu-gdn-q8-spec-tree-fanout!` so `state-i8-u8` and `state-scales` remain
;;      literally bit-identical (`0-ULP` zero-rollback!).
(def (execute-policy-sealed-gdn-q8-spec-tree!
       (topo : emmu-spec-tree-topology)
       (draft-toks : :u32vector)
       (target-toks : :u32vector)
       (n-heads : :fixnum)
       (dk : :fixnum)
       (dv : :fixnum)
       (state-i8-u8 : :u8vector)
       (state-scales : :f32vector)
       (q-tree : :f32vector)
       (k-tree : :f32vector)
       (v-tree : :f32vector)
       (alpha-tree : :f32vector)
       (beta-tree : :f32vector)
       (out-tree : :f32vector)
       (slab-pool : worker-slab-pool)
       (req-domain : :integer)
       (req-policy-seal : :string)
       (expected-domain : :integer)
       (expected-policy-seal : :string)
       commit?: (commit? #t)
       verify-attn2?: (verify-attn2? #t)
       dusa-masks: (dusa #f)
       desired-workers: (desired-w 0)
       domain-derive-fn: (derive-fn derive-policy-merkle-domain-u32))
  (cond
   ((or (<= req-domain 0) (<= expected-domain 0)
        (= (string-length req-policy-seal) 0)
        (= (string-length expected-policy-seal) 0))
    (hash ("ok" #f)
          ("code" 400)
          ("status" 'invalid-policy-binding)
          ("committed_len" 0)
          ("state_mutated" #f)))
   (else
    (let ((eff-req (derive-fn req-domain req-policy-seal))
          (eff-exp (derive-fn expected-domain expected-policy-seal)))
      (unless (and (integer? eff-req) (>= eff-req 1) (<= eff-req #xFFFFFFFF)
                   (integer? eff-exp) (>= eff-exp 1) (<= eff-exp #xFFFFFFFF))
        (error "execute-policy-sealed-gdn-q8-spec-tree!: derived u32 domain out of range"
               eff-req eff-exp))
      (if (not (and (= req-domain expected-domain)
                    (string=? req-policy-seal expected-policy-seal)))
        (hash ("ok" #f)
              ("code" 403)
              ("status" 'policy-or-tenant-mismatch)
              ("committed_len" 0)
              ("state_mutated" #f)
              ("effective_req_domain" eff-req)
              ("effective_exp_domain" eff-exp)
              ("u32_domain_collided" (= eff-req eff-exp)))
        (let ((a2 (and verify-attn2?
                       (verify-spec-tree-attn2-equivalence topo dusa-masks: dusa))))
          (if (and a2 (not (hash-get a2 "ok")))
            (hash ("ok" #f)
                  ("code" 422)
                  ("status" 'attn2-predicate-mismatch)
                  ("committed_len" 0)
                  ("state_mutated" #f)
                  ("attn2_equiv" a2))
            (let* ((K       (emmu-spec-tree-topology-k topo))
                   (rec     (verify-emmu-spec-tree-prefix!
                              topo draft-toks target-toks eff-req eff-exp))
                   (acc-len (emmu-spec-tree-receipt-accept-len rec))
                   (bonus   (emmu-spec-tree-receipt-bonus-tok rec))
                   (apath   (emmu-spec-tree-receipt-accept-path rec))
                   (clen    (if commit? acc-len 0))
                   (plan    (compile-emmu-gdn-q8-spec-plan n-heads K dk dv eff-req desired-w))
                   (slices  (execute-emmu-gdn-q8-spec-tree-fanout!
                              plan topo state-i8-u8 state-scales
                              q-tree k-tree v-tree alpha-tree beta-tree
                              apath clen eff-exp out-tree slab-pool)))
              (hash ("ok"               #t)
                    ("code"             200)
                    ("status"           (if commit? 'committed 'readonly-aborted))
                    ("k"                K)
                    ("domain_tag"       req-domain)
                    ("policy_seal"      req-policy-seal)
                    ("effective_domain" eff-req)
                    ("accept_len"       acc-len)
                    ("committed_len"    clen)
                    ("bonus_tok"        bonus)
                    ("accept_path"      apath)
                    ("slices"           slices)
                    ("state_mutated"    (and commit? (fx> clen 0)))
                    ("attn2_equiv"      a2))))))))))
