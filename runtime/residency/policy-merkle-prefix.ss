;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Policy-Sealed Tenant-Bound EMMU Merkle Prefix Deduplication & Multi-LoRA
;;; Subgroup Coalescing (`runtime/residency/policy-merkle-prefix.ss`,
;;; ADR-0099 x ADR-0105).
;;;
;;; Strict Zero-C & Plane-2 Guarantees:
;;;   - ZERO new C / Metal / CUDA lines; ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;;   - Closes the same-tenant cross-LoRA prefix aliasing vulnerability: two requests
;;;     from the SAME tenant (`domain_tag = 10`) running identical tokens under
;;;     different LoRA policies (e.g. `legal-v1` vs `legal-v2`, RLVR `actor` vs `ref`,
;;;     or a 1-ULP weight-swapped bundle) MUST NEVER share Plane-B KV prefix slots!
;;;   - Folds `(domain, policy_seal)` into a strictly non-zero `u32` effective Merkle
;;;     domain (`[1, 2^32 - 1]`) fed into real C11 `seal-and-dedup-emmu-merkle-prefix!`,
;;;     AND enforces an exact 64-bit collision-immune equality guard so even an
;;;     adversarial 32-bit fold collision forces `lcp = 0` with strictly disjoint slots!
;;;   - Subgroup coalescing (`seal-and-dedup-policy-merkle-subgroups!`) partitions
;;;     heterogeneous multi-LoRA / multi-tenant batches into `(domain, policy_seal)`
;;;     equivalence classes, runs real C11 `seal-and-dedup-emmu-merkle-prefix!` per
;;;     cohort, and remaps physical slot ranges to be globally disjoint across cohorts
;;;     — recovering prefix sharing INSIDE each cohort with ZERO cross-policy aliasing!

(import :tao3k/kontinuum/runtime/emmu/merkle-hybrid-graph
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle)

(export derive-policy-merkle-domain-u32
        policy-merkle-key
        seal-and-dedup-policy-merkle-prefix!
        seal-and-dedup-policy-merkle-subgroups!
        verify-phys-slot-map-isolation)

(def +u32-mask+ #xFFFFFFFF)

(def (policy-merkle-key (dom : :integer) (policy-seal : :string)) => :string
  (string-append (number->string dom) "|" policy-seal))

;; Derive a deterministic, strictly non-zero `u32` Merkle domain in `[1, 2^32 - 1]`
;; binding both tenant `domain_tag` and full `Delta-Strata` `policy_seal`.
(def (derive-policy-merkle-domain-u32 (dom : :integer) (policy-seal : :string)) => :integer
  (unless (and (integer? dom) (> dom 0))
    (error "derive-policy-merkle-domain-u32: domain must be strictly positive" dom))
  (unless (and (string? policy-seal) (> (string-length policy-seal) 0))
    (error "derive-policy-merkle-domain-u32: policy-seal must be a non-empty string" policy-seal))
  (let* ((h64 (fnv64-string (string-append "pmd-v1|" (policy-merkle-key dom policy-seal))))
         (lo  (bitwise-and h64 +u32-mask+))
         (hi  (bitwise-and (arithmetic-shift h64 -32) +u32-mask+))
         (mix (bitwise-xor lo hi)))
    (if (= mix 0) 1 mix)))

(def (%validate-batch-inputs tok-ids doms seals B nb bt)
  (unless (and (u32vector? tok-ids) (u32vector? doms) (list? seals)
               (fixnum? B) (fx>= B 1) (fx<= B 64)
               (fixnum? nb) (fx>= nb 1) (fx<= nb 1024)
               (fixnum? bt) (fx>= bt 1)
               (= (u32vector-length doms) B)
               (= (length seals) B)
               (>= (u32vector-length tok-ids) (fx* B (fx* nb bt))))
    (error "policy-merkle-prefix: invalid batch inputs" B nb bt))
  (let lp ((b 0) (xs seals))
    (when (fx< b B)
      (let ((d (u32vector-ref doms b))
            (s (car xs)))
        (unless (> d 0)
          (error "policy-merkle-prefix: zero/negative tenant domain rejected fail-closed" b d))
        (unless (and (string? s) (> (string-length s) 0))
          (error "policy-merkle-prefix: empty policy-seal rejected fail-closed" b s)))
      (lp (fx+ b 1) (cdr xs)))))

(def (%all-same-cohort? doms seals B)
  (let ((d0 (u32vector-ref doms 0))
        (s0 (car seals)))
    (let lp ((b 1) (xs (cdr seals)))
      (cond ((fx>= b B) #t)
            ((not (and (= (u32vector-ref doms b) d0) (equal? (car xs) s0))) #f)
            (else (lp (fx+ b 1) (cdr xs)))))))

(def (%make-disjoint-slot-map (B : :fixnum) (nb : :fixnum)) => :u32vector
  (let* ((tot  (fx* B nb))
         (pmap (make-u32vector tot 0)))
    (let lp ((i 0))
      (when (fx< i tot)
        (u32vector-set! pmap i i)
        (lp (fx+ i 1))))
    pmap))

;; Wave-wide policy-bound Merkle prefix deduplication backed by REAL C11
;; `seal-and-dedup-emmu-merkle-prefix!` (ADR-0105).
;; Optional `domain-derive-fn` allows adversarial red-team tests to inject a forced
;; 32-bit fold collision and prove the exact 64-bit equality guard still yields
;; `lcp == 0` with strictly disjoint physical slots!
(def (seal-and-dedup-policy-merkle-prefix! (tok-ids-u32 : :u32vector)
                                           (branch-domains : :u32vector)
                                           (policy-seals : :list)
                                           (batch-size : :fixnum)
                                           (n-blocks : :fixnum)
                                           (blk-tokens : :fixnum)
                                           (layer-kind : :fixnum)
                                           domain-derive-fn: (derive-fn derive-policy-merkle-domain-u32))
  (%validate-batch-inputs tok-ids-u32 branch-domains policy-seals batch-size n-blocks blk-tokens)
  (let ((eff-doms (make-u32vector batch-size 0)))
    (let lp ((b 0) (xs policy-seals))
      (when (fx< b batch-size)
        (let ((ed (derive-fn (u32vector-ref branch-domains b) (car xs))))
          (unless (and (integer? ed) (>= ed 1) (<= ed +u32-mask+))
            (error "seal-and-dedup-policy-merkle-prefix!: derived u32 domain out of range" ed))
          (u32vector-set! eff-doms b ed))
        (lp (fx+ b 1) (cdr xs))))
    (let* ((rec       (seal-and-dedup-emmu-merkle-prefix!
                        tok-ids-u32 eff-doms batch-size n-blocks blk-tokens layer-kind))
           (same?     (%all-same-cohort? branch-domains policy-seals batch-size))
           (raw-lcp   (emmu-merkle-prefix-receipt-lcp-blocks rec))
           (collided? (and (not same?) (> raw-lcp 0)))
           (naive     (fx* batch-size n-blocks))
           (safe-lcp  (if same? raw-lcp 0))
           (safe-ded  (if same? (emmu-merkle-prefix-receipt-dedup-blocks rec) naive))
           (safe-sav  (fx- naive safe-ded))
           (safe-pmap (if same?
                        (emmu-merkle-prefix-receipt-phys-slot-map rec)
                        (%make-disjoint-slot-map batch-size n-blocks))))
      (hash ("batch_size"         batch-size)
            ("n_blocks"           n-blocks)
            ("lcp_blocks"         safe-lcp)
            ("naive_blocks"       naive)
            ("dedup_blocks"       safe-ded)
            ("saved_blocks"       safe-sav)
            ("same_cohort"        same?)
            ("collision_guarded"  collided?)
            ("effective_domains"  eff-doms)
            ("phys_slot_map"      safe-pmap)
            ("hashes"             (emmu-merkle-prefix-receipt-hashes rec))))))

;; Heterogeneous multi-LoRA / multi-tenant subgroup prefix coalescing:
;; partitions `0..B-1` into exact `(domain, policy_seal)` equivalence classes,
;; runs real C11 `seal-and-dedup-emmu-merkle-prefix!` on each cohort, and assigns
;; globally disjoint physical slot offset intervals `[base_i, base_i + dedup_i)`.
;; Maximizes KV prefix sharing INSIDE every LoRA cohort (e.g. RLVR `actor` vs `ref`)
;; with ZERO cross-LoRA and ZERO cross-tenant aliasing!
(def (seal-and-dedup-policy-merkle-subgroups! (tok-ids-u32 : :u32vector)
                                              (branch-domains : :u32vector)
                                              (policy-seals : :list)
                                              (batch-size : :fixnum)
                                              (n-blocks : :fixnum)
                                              (blk-tokens : :fixnum)
                                              (layer-kind : :fixnum))
  (%validate-batch-inputs tok-ids-u32 branch-domains policy-seals batch-size n-blocks blk-tokens)
  (let ((groups-ht (make-hash-table))
        (order     '())
        (per-b-tok (fx* n-blocks blk-tokens)))
    (let lp ((b 0) (xs policy-seals))
      (when (fx< b batch-size)
        (let* ((d (u32vector-ref branch-domains b))
               (s (car xs))
               (k (policy-merkle-key d s))
               (cur (hash-get groups-ht k)))
          (if cur
            (hash-put! groups-ht k (cons b cur))
            (begin
              (hash-put! groups-ht k (list b))
              (set! order (cons (list k d s) order)))))
        (lp (fx+ b 1) (cdr xs))))
    (let* ((cohorts     (reverse order))
           (total-blks  (fx* batch-size n-blocks))
           (global-pmap (make-u32vector total-blks 0))
           (global-hash (make-u64vector total-blks 0))
           (slot-base   0)
           (total-saved 0)
           (c-summaries '()))
      (for-each
        (lambda (cinfo)
          (let* ((k     (list-ref cinfo 0))
                 (d     (list-ref cinfo 1))
                 (s     (list-ref cinfo 2))
                 (idxs  (reverse (hash-get groups-ht k)))
                 (m     (length idxs))
                 (ed    (derive-policy-merkle-domain-u32 d s))
                 (sub-t (make-u32vector (fx* m per-b-tok) 0))
                 (sub-d (make-u32vector m ed)))
            ;; Pack subgroup token rows
            (let rlp ((ri 0) (bs idxs))
              (when (pair? bs)
                (let ((src-off (fx* (car bs) per-b-tok))
                      (dst-off (fx* ri per-b-tok)))
                  (let ilp ((i 0))
                    (when (fx< i per-b-tok)
                      (u32vector-set! sub-t (fx+ dst-off i) (u32vector-ref tok-ids-u32 (fx+ src-off i)))
                      (ilp (fx+ i 1)))))
                (rlp (fx+ ri 1) (cdr bs))))
            (let* ((rec   (seal-and-dedup-emmu-merkle-prefix!
                            sub-t sub-d m n-blocks blk-tokens layer-kind))
                   (spmap (emmu-merkle-prefix-receipt-phys-slot-map rec))
                   (shash (emmu-merkle-prefix-receipt-hashes rec))
                   (lcp   (emmu-merkle-prefix-receipt-lcp-blocks rec))
                   (ded   (emmu-merkle-prefix-receipt-dedup-blocks rec))
                   (sav   (emmu-merkle-prefix-receipt-saved-blocks rec)))
              ;; Remap local physical slots into globally disjoint `[slot-base, slot-base + ded)`
              (let rlp ((ri 0) (bs idxs))
                (when (pair? bs)
                  (let ((gb-row (fx* (car bs) n-blocks))
                        (sr-row (fx* ri n-blocks)))
                    (let klp ((blk 0))
                      (when (fx< blk n-blocks)
                        (u32vector-set! global-pmap (fx+ gb-row blk)
                                        (fx+ slot-base (u32vector-ref spmap (fx+ sr-row blk))))
                        (u64vector-set! global-hash (fx+ gb-row blk)
                                        (u64vector-ref shash (fx+ sr-row blk)))
                        (klp (fx+ blk 1)))))
                  (rlp (fx+ ri 1) (cdr bs))))
              (set! c-summaries
                    (cons (hash ("cohort_key"       k)
                                ("domain_tag"       d)
                                ("policy_seal"      s)
                                ("effective_domain" ed)
                                ("branches"         idxs)
                                ("cohort_size"      m)
                                ("lcp_blocks"       lcp)
                                ("slot_base"        slot-base)
                                ("dedup_blocks"     ded)
                                ("saved_blocks"     sav))
                          c-summaries))
              (set! slot-base (fx+ slot-base ded))
              (set! total-saved (fx+ total-saved sav)))))
        cohorts)
      (hash ("batch_size"    batch-size)
            ("n_blocks"      n-blocks)
            ("cohort_count"  (length cohorts))
            ("naive_blocks"  total-blks)
            ("dedup_blocks"  slot-base)
            ("saved_blocks"  total-saved)
            ("cohorts"       (reverse c-summaries))
            ("phys_slot_map" global-pmap)
            ("hashes"        global-hash)))))

;; Exhaustive runtime audit: verifies that NO physical slot in `phys-slot-map`
;; is EVER shared between two branches with distinct `(domain, policy_seal)` OR
;; between two different logical block indices!
(def (verify-phys-slot-map-isolation (phys-slot-map : :u32vector)
                                     (branch-domains : :u32vector)
                                     (policy-seals : :list)
                                     (batch-size : :fixnum)
                                     (n-blocks : :fixnum))
  (let ((owner (make-hash-table-eq))
        (svec  (list->vector policy-seals)))
    (let blp ((b 0))
      (if (fx>= b batch-size)
        #t
        (let ((d (u32vector-ref branch-domains b))
              (s (vector-ref svec b))
              (row (fx* b n-blocks)))
          (let klp ((blk 0))
            (if (fx>= blk n-blocks)
              (blp (fx+ b 1))
              (let* ((slot (u32vector-ref phys-slot-map (fx+ row blk)))
                     (prev (hash-get owner slot)))
                (if (not prev)
                  (begin
                    (hash-put! owner slot (vector d s blk))
                    (klp (fx+ blk 1)))
                  (if (and (= (vector-ref prev 0) d)
                           (equal? (vector-ref prev 1) s)
                           (fx= (vector-ref prev 2) blk))
                    (klp (fx+ blk 1))
                    #f))))))))))
