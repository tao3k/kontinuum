;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Red-Team Tests for Theorems 50-52 & [RED-NEG 48..50]:
;;;   1. Reusable UMA-Bounded `BankedGdnPool.` (`<= 512 MiB`, free-before-grow,
;;;      `0` GPU allocs on reuse hit, mandatory pre-Wave-0 prefix blit guard).
;;;   2. Zero-Hardcoding Quotient Algebra (`BpeStructuralQuotientNormalizer.`,
;;;      `EquivalencePartitionNormalizer.`, `ModelEmbeddingQuotientNormalizer.`,
;;;      and custom POO/CLOS-MOP `quotient-piece-key` subclasses).
;;;   3. 4-Dim `DraftFederationArbiter.` x Quotient `Trace-JIT` anti-shadowing,
;;;      O(1) Maxwell fastpath parity, and canonical sub-alphabet closure `V_N`.

(import :std/test
        (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/wavefront/banked-gdn-pool
        :tao3k/kontinuum/runtime/epistemic-collapse/canonical-quotient-verifier
        :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/draft-federation-arbiter
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter)

(export banked-gdn-pool-and-zero-hardcoding-quotient-pbt-test)

(def +mock-lane-bytes+ 53477376) ;; 51 MiB (OpenJEV-4B 24-layer GDN bank/lane)

(def banked-gdn-pool-and-zero-hardcoding-quotient-pbt-test
  (test-suite "BankedGdnPool UMA Reuse, Zero-Hardcoding Quotient & Federation Closure (Thm 50-52)"

    (test-case "Theorem 50 & [RED-NEG 48a..48c]: UMA-bounded reuse, free-before-grow & blit guard"
      (let* ((prog-a     (list 'mock-prog-a))
             (prog-b     (list 'mock-prog-b))
             (live-bytes (box 0))
             (peak-live  (box 0))
             (alloc-fn   (lambda (_prog k)
                           (let ((bytes (* k +mock-lane-bytes+)))
                             (set-box! live-bytes (+ (unbox live-bytes) bytes))
                             (when (> (unbox live-bytes) (unbox peak-live))
                               (set-box! peak-live (unbox live-bytes)))
                             (vector k 0 0 #f #f '() bytes))))
             (free-fn    (lambda (_prog bk)
                           (set-box! live-bytes (- (unbox live-bytes) (vector-ref bk 6)))))
             (pool       (create-banked-gdn-pool)))
        ;; Capabilities check via CLOS-MOP `policy-append`
        (check (and (memq 'uma-bounded-banked-gdn-reuse (engine-capabilities BankedGdnPool.)) #t) => #t)
        ;; 1. Cold acquire `K = 4` (`204 MiB`)
        (let-values (((b1 hit1?) (banked-gdn-pool-acquire! pool prog-a 4 alloc-fn free-fn)))
          (check (vector? b1) => #t)
          (check hit1? => #f)
          ;; [RED-NEG 48b]: Wave 0 MUST be rejected before prefix blit!
          (check (banked-gdn-pool-wave-zero-admissible? pool prog-a 4) => #f)
          (banked-gdn-pool-mark-blitted! pool prog-a 4)
          (check (banked-gdn-pool-wave-zero-admissible? pool prog-a 4) => #t)
          (banked-gdn-pool-mark-dirty! pool)
          (check (banked-gdn-pool-wave-zero-admissible? pool prog-a 4) => #f))
        ;; 2. Same-prog reuse hits (`K = 4` and `K = 2`) -> ZERO new allocations!
        (let-values (((b2 hit2?) (banked-gdn-pool-acquire! pool prog-a 4 alloc-fn free-fn)))
          (check (vector? b2) => #t)
          (check hit2? => #t)
          (check (banked-gdn-pool-wave-zero-admissible? pool prog-a 4) => #f)
          (banked-gdn-pool-mark-blitted! pool prog-a 4)
          (check (banked-gdn-pool-wave-zero-admissible? pool prog-a 4) => #t))
        (let-values (((b3 hit3?) (banked-gdn-pool-acquire! pool prog-a 2 alloc-fn free-fn)))
          (check (vector? b3) => #t)
          (check hit3? => #t))
        (let ((st (banked-gdn-pool-stats pool)))
          (check (cdr (assq 'allocs st)) => 1)
          (check (cdr (assq 'reuses st)) => 2)
          (check (cdr (assq 'frees st)) => 0))
        ;; 3. [RED-NEG 48c]: Grow `K = 4 -> K = 8` MUST free `K = 4` FIRST so live peak stays `<= 512 MiB`!
        (let-values (((b4 hit4?) (banked-gdn-pool-acquire! pool prog-a 8 alloc-fn free-fn)))
          (check (vector? b4) => #t)
          (check hit4? => #f)
          (check (<= (unbox peak-live) +banked-gdn-pool-max-uma-bytes+) => #t)
          (check (cdr (assq 'frees (banked-gdn-pool-stats pool))) => 1))
        ;; 4. [RED-NEG 48a]: Different `prog-b` NEVER reuses `prog-a`'s bank!
        (check (banked-gdn-pool-admissible-reuse? pool prog-b 4) => #f)
        (let-values (((b5 hit5?) (banked-gdn-pool-acquire! pool prog-b 4 alloc-fn free-fn)))
          (check (vector? b5) => #t)
          (check hit5? => #f)
          (check (cdr (assq 'frees (banked-gdn-pool-stats pool))) => 2))
        ;; 5. Out-of-bounds `K = 9` or UMA-overflow allocation rejected fail-closed!
        (let-values (((b6 hit6?) (banked-gdn-pool-acquire! pool prog-b 9 alloc-fn free-fn)))
          (check b6 => #f)
          (check hit6? => #f))
        (let ((tiny-pool (create-banked-gdn-pool max-uma-bytes: 100000000)))
          (let-values (((bt ht?) (banked-gdn-pool-acquire! tiny-pool prog-a 4 alloc-fn free-fn)))
            (check bt => #f)
            (check ht? => #f)))
        ;; 6. Clean release -> `live-bytes == 0` and `allocs == frees`!
        (banked-gdn-pool-release! pool free-fn)
        (check (unbox live-bytes) => 0)
        (let ((st (banked-gdn-pool-stats pool)))
          (check (cdr (assq 'allocs st)) => (cdr (assq 'frees st)))
          (check (cdr (assq 'has-bank? st)) => #f))))

    (test-case "Theorem 51 & [RED-NEG 49]: Zero-hardcoding BPE-structural, Union-Find & Embedding quotients"
      ;; 1. Pure BPE/Unicode surface algebra (`0` hardcoded word lists, works on Chinese + English!)
      (let* ((pieces '#(" " "  " "\x201C;" "\x201D;" " Shannon" " shannon"
                        " however" " but" "数据" "数据" "资料"))
             (decode (lambda (t) (vector-ref pieces t)))
             (qs-str (make-bpe-quotient-session (vector-length pieces) decode)))
        (check (quotient-verify-table-idempotent? qs-str) => #t)
        ;; Whitespace, typographic quotes, and exact duplicate UTF-8 BPE pieces ("数据") collapse!
        (check (quotient-normalize-token qs-str 1) => 0)
        (check (quotient-normalize-token qs-str 3) => 2)
        (check (quotient-normalize-token qs-str 9) => 8)
        ;; Distinct natural-language tokens (proper nouns, Chinese words, English words) NEVER collapse!
        (check (quotient-normalize-token qs-str 4) => 4)
        (check (quotient-normalize-token qs-str 5) => 5)
        (check (quotient-normalize-token qs-str 6) => 6)
        (check (quotient-normalize-token qs-str 7) => 7)
        (check (quotient-normalize-token qs-str 10) => 10))
      ;; 2. Transitive Union-Find equivalence closure (`[RED-NEG 49]` anti-non-transitivity)
      (let ((qs-eq (make-equivalence-quotient-session 12 '((10 . 6) (6 . 2) (9 5 3)))))
        (check (quotient-verify-table-idempotent? qs-eq) => #t)
        (check (quotient-normalize-token qs-eq 10) => 2)
        (check (quotient-normalize-token qs-eq 6) => 2)
        (check (quotient-normalize-token qs-eq 2) => 2)
        (check (quotient-normalize-token qs-eq 9) => 3)
        (check (quotient-normalize-token qs-eq 5) => 3)
        (check (quotient-normalize-token qs-eq 7) => 7))
      ;; 3. Model-intrinsic embedding cosine geometry (`0` hardcoded words, language-agnostic!)
      (let* ((embs   (vector (f32vector 1.0 0.0 0.0)
                             (f32vector 0.99 0.05 0.0)   ;; cos > 0.99 with 0
                             (f32vector 0.0 1.0 0.0)
                             (f32vector 0.04 0.99 0.0)   ;; cos > 0.99 with 2
                             (f32vector 0.0 0.0 1.0)))   ;; orthogonal singleton
             (qs-emb (make-embedding-quotient-session
                       5 (lambda (t) (vector-ref embs t))
                       cosine-threshold-milli: 950)))
        (check (quotient-verify-table-idempotent? qs-emb) => #t)
        (check (quotient-normalize-token qs-emb 1) => 0)
        (check (quotient-normalize-token qs-emb 3) => 2)
        (check (quotient-normalize-token qs-emb 4) => 4))
      ;; 4. Open POO/CLOS-MOP subclass overriding `quotient-piece-key`
      (let ()
        (.def (CustomTagNormalizer. self [CanonicalQuotientNormalizerBase.])
          policy: 'custom-tag)
        (without-observation
          (lambda ()
            (.defmethod (quotient-piece-key (n (prototype CustomTagNormalizer.)) piece)
              (if (or (string=? piece "<A>") (string=? piece "<B>")) "TAG:AB" (string-append "ID:" piece)))))
        (let* ((ps '#("<A>" "<B>" "<C>"))
               (qs (make-bpe-quotient-session 3 (lambda (t) (vector-ref ps t))
                                              normalizer: CustomTagNormalizer.)))
          (check (quotient-verify-table-idempotent? qs) => #t)
          (check (quotient-normalize-token qs 1) => 0)
          (check (quotient-normalize-token qs 2) => 2))))

    (test-case "Theorem 52 & [RED-NEG 50]: Federation O(1) fastpath parity, anti-shadowing & V_N closure"
      ;; Verify exact parity between CLOS-MOP generic and O(1) fastpath across full matrix
      (for-each
        (lambda (tier)
          (for-each
            (lambda (sx-br)
              (for-each
                (lambda (sx-n)
                  (for-each
                    (lambda (tj-n)
                      (let ((w-mop (draft-federation-arbitrate DraftFederationArbiter. sx-n sx-br tj-n tier))
                            (w-q   (draft-federation-arbitrate QuotientDraftFederationArbiter. sx-n sx-br tj-n tier)))
                        (check w-mop => w-q)))
                    '(1 2 4 6 10 16)))
                '(1 2 3 5 8)))
            '(0 1 2)))
        '(miss lo4 hi6))
      ;; [RED-NEG 50]: Short suffix repeat (`sxLen=3`) CANNOT shadow canonical `hi6` (`tjLen=10`) or `lo4` (`tjLen=6`)!
      (check (draft-federation-arbitrate QuotientDraftFederationArbiter. 3 0 10 'hi6) => 'trace-jit)
      (check (draft-federation-arbitrate QuotientDraftFederationArbiter. 3 0 6 'lo4) => 'trace-jit)
      ;; Live `draft-federation-select-wave!` with Quotient `TraceJitWaveBridge.` stages strictly `V_N` tokens!
      (let* ((qs    (make-equivalence-quotient-session 20 '((1 . 2) (3 . 4) (6 . 7) (8 . 9))))
             (br    (create-trace-jit-wave-bridge
                      anchor-window: 6 lo-anchor-window: 4 learn-span-len: 12 learn-stride: 4
                      promote-hits: 1 quotient-opt: qs))
             (sx    (create-suffix-window-drafter 64))
             (ring  (make-s32vector 32 0))
             (vt    (make-s32vector 16 0))
             (vp    (make-s32vector 16 -1))
             (anc   '(2 4 5 7 9 10))
             (span  (s32vector 11 12 13 14 9 7 4 15 16 17 18 19)))
        ;; Harvest normalized span (`promote-hits: 1`)
        (trace-jit-bridge-seed-tokens! br anc #t)
        (trace-jit-bridge-observe-committed! br 10 span 12 #f)
        ;; Re-seed canonical equivalent anchor `(1 3 5 6 8 10)` on cold peer & arbitrate against short `sx-n=3`!
        (trace-jit-bridge-reset-context! br)
        (trace-jit-bridge-seed-tokens! br '(1 3 5 6 8 10) #t)
        (let-values (((win wn _br hit?)
                      (draft-federation-select-wave!
                        QuotientDraftFederationArbiter. sx ring 0 10
                        3 0 16 4 #f 1 br vt vp 32 #f #f)))
          (check win => 'trace-jit)
          (check hit? => #t)
          (check (fx> wn 6) => #t)
          ;; Every drafted token `vt[1..wn-1]` lies strictly in `V_N = {v | N(v) == v}`!
          (do ((i 1 (fx+ i 1))) ((fx>= i wn))
            (check (quotient-token-idempotent? qs (s32vector-ref vt i)) => #t)))))))
