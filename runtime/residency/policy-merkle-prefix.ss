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

(import :tao3k/kontinuum/runtime/emmu-kv/merkle-hybrid-graph
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle)

(export derive-policy-merkle-domain-u32
        policy-merkle-key
        seal-and-dedup-policy-merkle-prefix!
        seal-and-dedup-policy-merkle-subgroups!
        seal-and-dedup-policy-merkle-radix!
        compute-layer-causal-prefix-seals
        compute-sublayer-causal-prefix-seals
        seal-and-dedup-layer-causal-radix!
        verify-phys-slot-map-isolation
        verify-phys-slot-map-prefix-soundness)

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

(def (%pm-hex64 (v : :integer)) => :string
  (let* ((s   (number->string (bitwise-and v #xFFFFFFFFFFFFFFFF) 16))
         (pad (max 0 (- 16 (string-length s)))))
    (string-append (make-string pad #\0) s)))

(def (%tok-block-equal? (tok-ids : :u32vector) (b1 : :fixnum) (b2 : :fixnum)
                        (blk : :fixnum) (n-blocks : :fixnum) (blk-tokens : :fixnum))
  (let* ((row-tok (fx* n-blocks blk-tokens))
         (off1    (fx+ (fx* b1 row-tok) (fx* blk blk-tokens)))
         (off2    (fx+ (fx* b2 row-tok) (fx* blk blk-tokens))))
    (let lp ((i 0))
      (cond ((fx>= i blk-tokens) #t)
            ((not (= (u32vector-ref tok-ids (fx+ off1 i))
                     (u32vector-ref tok-ids (fx+ off2 i))))
             #f)
            (else (lp (fx+ i 1)))))))

;; Block-level Merkle hash radix/trie prefix coalescing backed by a SINGLE real
;; C11 `seal-and-dedup-emmu-merkle-prefix!` call (`ADR-0105`).
;; Solves uneven-fork drag (where 1 short request drags down 3 long-shared requests
;; inside the same subgroup) while remaining 100% collision-free against BOTH
;; 32-bit effective-domain fold collisions AND 64-bit FNV-64 hash collisions:
;;   - Trie key binds `(domain, policy_seal, blk, parent_slot, h64)`.
;;   - `parent_slot` enforces strict prefix chaining (`0..blk-1` already shared).
;;   - `verify-exact-tokens?: #t` (default) verifies the exact `blk-tokens` slice
;;     on every candidate bucket hit and chains bucket entries on collision!
(def (seal-and-dedup-policy-merkle-radix! (tok-ids-u32 : :u32vector)
                                          (branch-domains : :u32vector)
                                          (policy-seals : :list)
                                          (batch-size : :fixnum)
                                          (n-blocks : :fixnum)
                                          (blk-tokens : :fixnum)
                                          (layer-kind : :fixnum)
                                          domain-derive-fn: (derive-fn derive-policy-merkle-domain-u32)
                                          verify-exact-tokens?: (verify-exact? #t)
                                          hash-override-fn: (hash-ovr #f))
  (%validate-batch-inputs tok-ids-u32 branch-domains policy-seals batch-size n-blocks blk-tokens)
  (let ((eff-doms (make-u32vector batch-size 0))
        (svec     (list->vector policy-seals)))
    (let lp ((b 0))
      (when (fx< b batch-size)
        (let ((ed (derive-fn (u32vector-ref branch-domains b) (vector-ref svec b))))
          (unless (and (integer? ed) (>= ed 1) (<= ed +u32-mask+))
            (error "seal-and-dedup-policy-merkle-radix!: derived u32 domain out of range" ed))
          (u32vector-set! eff-doms b ed))
        (lp (fx+ b 1))))
    (let* ((rec        (seal-and-dedup-emmu-merkle-prefix!
                         tok-ids-u32 eff-doms batch-size n-blocks blk-tokens layer-kind))
           (hashes     (emmu-merkle-prefix-receipt-hashes rec))
           (total-blks (fx* batch-size n-blocks))
           (pmap       (make-u32vector total-blks 0))
           (rc-tmp     (make-u32vector total-blks 0))
           (trie-ht    (make-hash-table))
           (next-slot  0)
           (saved      0)
           (collisions 0))
      (let blp ((b 0))
        (when (fx< b batch-size)
          (let ((dom   (u32vector-ref branch-domains b))
                (pseal (vector-ref svec b))
                (row   (fx* b n-blocks)))
            (let klp ((blk 0) (parent-slot -1))
              (when (fx< blk n-blocks)
                (let* ((idx   (fx+ row blk))
                       (raw-h (u64vector-ref hashes idx))
                       (hval  (if (procedure? hash-ovr) (hash-ovr b blk raw-h) raw-h))
                       (bkey  (string-append (number->string dom) "|" pseal "|"
                                             (number->string blk) "|"
                                             (number->string parent-slot) "|"
                                             (number->string hval)))
                       (bkt   (or (hash-get trie-ht bkey) '()))
                       (hit   (let slp ((xs bkt))
                                (cond
                                 ((null? xs) #f)
                                 ((or (not verify-exact?)
                                      (%tok-block-equal?
                                        tok-ids-u32 b (caar xs) blk n-blocks blk-tokens))
                                  (cdar xs))
                                 (else
                                  (set! collisions (fx+ collisions 1))
                                  (slp (cdr xs)))))))
                  (if hit
                    (begin
                      (u32vector-set! pmap idx hit)
                      (u32vector-set! rc-tmp hit (fx+ (u32vector-ref rc-tmp hit) 1))
                      (set! saved (fx+ saved 1))
                      (klp (fx+ blk 1) hit))
                    (let ((slot next-slot))
                      (set! next-slot (fx+ next-slot 1))
                      (u32vector-set! pmap idx slot)
                      (u32vector-set! rc-tmp slot 1)
                      (hash-put! trie-ht bkey (cons (cons b slot) bkt))
                      (klp (fx+ blk 1) slot)))))))
          (blp (fx+ b 1))))
      (let ((refcounts (make-u32vector next-slot 0))
            (shared    0))
        (let rlp ((s 0))
          (when (fx< s next-slot)
            (let ((rc (u32vector-ref rc-tmp s)))
              (u32vector-set! refcounts s rc)
              (when (fx> rc 1) (set! shared (fx+ shared 1))))
            (rlp (fx+ s 1))))
        (hash ("batch_size"              batch-size)
              ("n_blocks"                n-blocks)
              ("naive_blocks"            total-blks)
              ("dedup_blocks"            next-slot)
              ("saved_blocks"            saved)
              ("shared_prefix_blocks"    shared)
              ("hash_collisions_guarded" collisions)
              ("effective_domains"       eff-doms)
              ("slot_refcounts"          refcounts)
              ("phys_slot_map"           pmap)
              ("hashes"                  hashes))))))

;; Compute causal layer-cumulative FNV-64 prefix policy seals for layers `0..n-layers-1`.
;;   - `pre-sigs`: non-`lm_head` negative-layer deltas (e.g. `embed_tokens`) — conservatively
;;     folded into `s_{-1}` so they isolate ALL backbone layers `0..n-layers-1`.
;;   - `layer-sigs-ht`: fixnum `L` -> ordered list of canonical content-signature strings
;;     for active deltas at layer `L` (omitting bundle/delta names when empty).
;;   - `lm-head-sigs`: post-backbone `layer = -1, target = 'lm_head` delta signatures —
;;     folded ONLY into `lm-head-seal` so `lm_head`-only LoRAs share 100% of backbone KV!
;; Returns `(values prefix-seals-vector pre-backbone-seal lm-head-seal)`.
(def (compute-layer-causal-prefix-seals (base-model : :string)
                                        (dtag : :integer)
                                        (pre-sigs : :list)
                                        layer-sigs-ht
                                        (lm-head-sigs : :list)
                                        (n-layers : :fixnum))
  (unless (and (string? base-model) (> (string-length base-model) 0)
               (integer? dtag) (> dtag 0)
               (fixnum? n-layers) (fx>= n-layers 1) (fx<= n-layers 256))
    (error "compute-layer-causal-prefix-seals: invalid arguments" base-model dtag n-layers))
  (let* ((join-sigs (lambda (xs)
                      (if (null? xs)
                        "none"
                        (apply string-append
                               (cons (car xs)
                                     (map (lambda (s) (string-append ";" s)) (cdr xs)))))))
         (pre-seal  (%pm-hex64
                      (fnv64-string
                        (string-append "lcp-pre-v1|" base-model "|"
                                       (number->string dtag) "|"
                                       (join-sigs pre-sigs)))))
         (lm-seal   (%pm-hex64
                      (fnv64-string
                        (string-append "lcp-lm-v1|" base-model "|"
                                       (number->string dtag) "|"
                                       (join-sigs lm-head-sigs)))))
         (out       (make-vector n-layers "")))
    (let lp ((l 0) (prev pre-seal))
      (when (fx< l n-layers)
        (let* ((lsigs (or (and (hash-table? layer-sigs-ht) (hash-get layer-sigs-ht l)) '()))
               (cur   (%pm-hex64
                        (fnv64-string
                          (string-append "L" (number->string l) "|" prev "|" (join-sigs lsigs))))))
          (vector-set! out l cur)
          (lp (fx+ l 1) cur))))
    (values out pre-seal lm-seal)))

;; Sub-layer causal cumulative FNV-64 prefix seals splitting pre-KV vs post-KV deltas:
;;   - `kv[L]   = fnv64("L" L "|KV|" exit[L-1] "|" join(pre-kv[L]))`
;;   - `exit[L] = fnv64("L" L "|EX|" kv[L]     "|" join(post-kv[L]))`
;; Post-KV deltas (`o_proj`/`out_proj`/`gate_proj`/`up_proj`/`down_proj`/MLP) execute
;; strictly AFTER layer `L`'s KV/GDN cache write, so two branches differing only in
;; post-KV deltas at layer `L` share layer `L`'s KV cache too (diverging at `L + 1`,
;; or sharing 100% of backbone KV when `L = n-layers - 1`). Unknown targets fail closed
;; in `pre-kv-ht`. Returns `(values kv-seals-vec exit-seals-vec pre-seal lm-seal)`.
(def (compute-sublayer-causal-prefix-seals (base-model : :string)
                                           (dtag : :integer)
                                           (pre-sigs : :list)
                                           pre-kv-ht
                                           post-kv-ht
                                           (lm-head-sigs : :list)
                                           (n-layers : :fixnum))
  (unless (and (string? base-model) (> (string-length base-model) 0)
               (integer? dtag) (> dtag 0)
               (fixnum? n-layers) (fx>= n-layers 1) (fx<= n-layers 256))
    (error "compute-sublayer-causal-prefix-seals: invalid arguments" base-model dtag n-layers))
  (let* ((join-sigs (lambda (xs)
                      (if (null? xs)
                        "none"
                        (apply string-append
                               (cons (car xs)
                                     (map (lambda (s) (string-append ";" s)) (cdr xs)))))))
         (pre-seal  (%pm-hex64
                      (fnv64-string
                        (string-append "lcp-pre-v1|" base-model "|"
                                       (number->string dtag) "|"
                                       (join-sigs pre-sigs)))))
         (lm-seal   (%pm-hex64
                      (fnv64-string
                        (string-append "lcp-lm-v1|" base-model "|"
                                       (number->string dtag) "|"
                                       (join-sigs lm-head-sigs)))))
         (kv-out    (make-vector n-layers ""))
         (ex-out    (make-vector n-layers "")))
    (let lp ((l 0) (prev-ex pre-seal))
      (when (fx< l n-layers)
        (let* ((pres (or (and (hash-table? pre-kv-ht)  (hash-get pre-kv-ht  l)) '()))
               (post (or (and (hash-table? post-kv-ht) (hash-get post-kv-ht l)) '()))
               (kvs  (%pm-hex64
                       (fnv64-string
                         (string-append "L" (number->string l) "|KV|" prev-ex "|" (join-sigs pres)))))
               (exs  (%pm-hex64
                       (fnv64-string
                         (string-append "L" (number->string l) "|EX|" kvs "|" (join-sigs post))))))
          (vector-set! kv-out l kvs)
          (vector-set! ex-out l exs)
          (lp (fx+ l 1) exs))))
    (values kv-out ex-out pre-seal lm-seal)))

;; Canonical equivalence-class numbering for `((domain[b], seal[b]))_{b=0..B-1}`
;; so two layers inducing the exact same tenant x policy partition share the exact
;; same canonical radix `phys_slot_map` (with `verify-exact-tokens?: #t`).
(def (%canonical-cohort-partition-key (lkind : :fixnum)
                                      (branch-domains : :u32vector)
                                      (lseals : :list)
                                      (batch-size : :fixnum))
  (let ((cmap   (make-hash-table))
        (next-c 0)
        (svec   (list->vector lseals))
        (parts  (list (string-append (number->string lkind) ":"))))
    (let lp ((b 0) (acc parts))
      (if (fx>= b batch-size)
        (apply string-append (reverse acc))
        (let* ((k   (policy-merkle-key (u32vector-ref branch-domains b) (vector-ref svec b)))
               (cid (or (hash-get cmap k)
                        (let ((c next-c))
                          (set! next-c (fx+ next-c 1))
                          (hash-put! cmap k c)
                          c))))
          (lp (fx+ b 1) (cons (string-append (number->string cid) ",") acc)))))))

;; Multi-layer hybrid-schedule causal Merkle radix deduplication.
;; `branch-layer-seals`: list of `B` vectors (each length `n-layers`) from
;; `compute-layer-causal-prefix-seals` / `compute-sublayer-causal-prefix-seals`.
;;   - `reuse-by-partition?: #f` (default): caches only on exact `(layer-kind, lseals)`
;;     so every layer carries its own exact C11 domain-bound `hashes`.
;;   - `reuse-by-partition?: #t`: requires `verify-exact-tokens?: #t`; caches on
;;     canonical `(layer-kind, equivalence-partition)` to eliminate redundant C11 calls
;;     across homogeneous shallow layers (`O(#partitions)` instead of `O(n_layers)`),
;;     honestly marking reused receipts `"hashes_layer_exact" #f` (never spoofing hashes!).
(def (seal-and-dedup-layer-causal-radix! (tok-ids-u32 : :u32vector)
                                         (branch-domains : :u32vector)
                                         (branch-layer-seals : :list)
                                         (batch-size : :fixnum)
                                         (n-blocks : :fixnum)
                                         (blk-tokens : :fixnum)
                                         (layer-kinds : :u8vector)
                                         verify-exact-tokens?: (verify-exact? #t)
                                         reuse-by-partition?: (reuse-part? #f))
  (let ((nl (u8vector-length layer-kinds)))
    (unless (and (fx>= nl 1) (fx<= nl 256)
                 (= (length branch-layer-seals) batch-size)
                 (or (not reuse-part?) verify-exact?)
                 (let lp ((xs branch-layer-seals))
                   (or (null? xs)
                       (and (vector? (car xs)) (fx= (vector-length (car xs)) nl)
                            (lp (cdr xs))))))
      (error "seal-and-dedup-layer-causal-radix!: invalid arguments or partition reuse without exact token check"
             batch-size nl reuse-part? verify-exact?))
    (let ((receipts   (make-vector nl #f))
          (rcache     (make-hash-table))
          (tot-naive  0)
          (tot-dedup  0)
          (tot-saved  0)
          (shallow    0)
          (first-div  -1)
          (c11-calls  0)
          (reused     0))
      (let lp ((l 0))
        (when (fx< l nl)
          (let* ((lkind  (u8vector-ref layer-kinds l))
                 (lseals (map (lambda (v) (vector-ref v l)) branch-layer-seals))
                 (same?  (%all-same-cohort? branch-domains lseals batch-size))
                 (ckey   (if reuse-part?
                           (%canonical-cohort-partition-key lkind branch-domains lseals batch-size)
                           (apply string-append
                                  (cons (string-append (number->string lkind) ":")
                                        (map (lambda (s) (string-append s "|")) lseals)))))
                 (cached (hash-get rcache ckey))
                 (lrec   (if cached
                           (begin
                             (set! reused (fx+ reused 1))
                             (if reuse-part?
                               (let ((copy (hash-copy cached)))
                                 (hash-put! copy "hashes_layer_exact" #f)
                                 (hash-put! copy "partition_reused" #t)
                                 copy)
                               cached))
                           (let ((r (seal-and-dedup-policy-merkle-radix!
                                      tok-ids-u32 branch-domains lseals
                                      batch-size n-blocks blk-tokens lkind
                                      verify-exact-tokens?: verify-exact?)))
                             (hash-put! r "hashes_layer_exact" #t)
                             (hash-put! r "partition_reused" #f)
                             (set! c11-calls (fx+ c11-calls 1))
                             (hash-put! rcache ckey r)
                             r))))
            (when same? (set! shallow (fx+ shallow 1)))
            (when (and (not same?) (fx= first-div -1)) (set! first-div l))
            (set! tot-naive (fx+ tot-naive (hash-get lrec "naive_blocks")))
            (set! tot-dedup (fx+ tot-dedup (hash-get lrec "dedup_blocks")))
            (set! tot-saved (fx+ tot-saved (hash-get lrec "saved_blocks")))
            (vector-set! receipts l lrec)
            (lp (fx+ l 1)))))
      (hash ("n_layers"              nl)
            ("batch_size"            batch-size)
            ("n_blocks"              n-blocks)
            ("total_naive_blocks"    tot-naive)
            ("total_dedup_blocks"    tot-dedup)
            ("total_saved_blocks"    tot-saved)
            ("shallow_shared_layers" shallow)
            ("first_divergent_layer" first-div)
            ("c11_seal_calls"        c11-calls)
            ("cache_reused_layers"   reused)
            ("reuse_by_partition"    reuse-part?)
            ("hashes_layer_exact"    (or (not reuse-part?) (fx= reused 0)))
            ("layer_receipts"        receipts)))))

;; Exhaustive prefix-chain soundness auditor: verifies that whenever two logical
;; entries `(b1, k1)` and `(b2, k2)` map to the SAME physical slot:
;;   1. `k1 == k2` (never aliases across block depths),
;;   2. `domain(b1) == domain(b2)` and `policy_seal(b1) == policy_seal(b2)`, AND
;;   3. EVERY token block `0..k1` is bit-identical across `b1` and `b2`!
(def (verify-phys-slot-map-prefix-soundness (phys-slot-map : :u32vector)
                                            (tok-ids-u32 : :u32vector)
                                            (branch-domains : :u32vector)
                                            (policy-seals : :list)
                                            (batch-size : :fixnum)
                                            (n-blocks : :fixnum)
                                            (blk-tokens : :fixnum))
  (let ((owner (make-hash-table-eq))
        (svec  (list->vector policy-seals)))
    (let blp ((b 0))
      (if (fx>= b batch-size)
        #t
        (let ((d   (u32vector-ref branch-domains b))
              (s   (vector-ref svec b))
              (row (fx* b n-blocks)))
          (let klp ((blk 0))
            (if (fx>= blk n-blocks)
              (blp (fx+ b 1))
              (let* ((slot (u32vector-ref phys-slot-map (fx+ row blk)))
                     (prev (hash-get owner slot)))
                (if (not prev)
                  (begin
                    (hash-put! owner slot (vector b d s blk))
                    (klp (fx+ blk 1)))
                  (let ((pb (vector-ref prev 0)))
                    (if (and (= (vector-ref prev 1) d)
                             (equal? (vector-ref prev 2) s)
                             (fx= (vector-ref prev 3) blk)
                             (let plp ((j 0))
                               (cond ((fx> j blk) #t)
                                     ((not (%tok-block-equal?
                                             tok-ids-u32 b pb j n-blocks blk-tokens))
                                      #f)
                                     (else (plp (fx+ j 1))))))
                      (klp (fx+ blk 1))
                      #f)))))))))))
