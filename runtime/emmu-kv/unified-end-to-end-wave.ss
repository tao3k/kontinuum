;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Hexagonal Policy Owner for ADR-0113:
;;;   Unified End-to-End Whole-Layer Pipeline Fusion:
;;;   0-ULP Merkle x 11-Lever Metal 3 MoE Ring x Causal Leaf-Tail Extraction x
;;;   ARM64 I8MM Active-Subspace Q6_K Sparse LM-Head x Surgical CEGAR Margin Gate
;;;   (`runtime/emmu-kv/unified-end-to-end-wave.ss`, `Runtime.emmu +unified-end-to-end-wave`).
;;;
;;; Pure Hexagonal Yuanxu DI:
;;;   - ZERO static imports of sibling `./runtime/` modules (composes backbone
;;;     via explicit higher-order `backbone-fn` injection!).
;;;   - ZERO hardcoded model names or layer counts; ZERO `getenv()`.

(import :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/ops/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-spawn))

(export UnifiedE2EWavePolicy
        make-unified-e2e-wave-policy
        unified-e2e-wave-policy?
        unified-e2e-wave-caps
        coalesce-active-subspace-union
        plan-unified-e2e-wave
        open-e2e-lmhead-ctx
        close-e2e-lmhead-ctx!
        project-e2e-leaf-tails-sparse!
        project-e2e-leaf-tails-dense-ref!
        merge-e2e-cegar-clean-freeze!
        execute-unified-e2e-overlapped!)

(defstruct UnifiedE2EWavePolicy
  (vocab-size hidden-dim max-reqs max-cands k-top
   margin-tau-milli softcap audit-exact?)
  transparent: #t)

(def (make-unified-e2e-wave-policy
      vocab-size: (vocab-size : :fixnum := 16384)
      hidden-dim: (hidden-dim : :fixnum := 512)
      max-reqs: (max-reqs : :fixnum := 32)
      max-cands: (max-cands : :fixnum := 512)
      k-top: (k-top : :fixnum := 4)
      margin-tau-milli: (margin-tau-milli : :fixnum := 250)
      softcap: (softcap : :flonum := 0.0)
      audit-exact?: (audit-exact? : :boolean := #f))
  (unless (and (> vocab-size 0) (<= vocab-size 262144))
    (error "make-unified-e2e-wave-policy: vocab-size out of range" vocab-size))
  (unless (and (>= hidden-dim 256) (= (modulo hidden-dim 256) 0))
    (error "make-unified-e2e-wave-policy: hidden-dim must be multiple of 256" hidden-dim))
  (unless (and (> max-reqs 0) (<= max-reqs 256))
    (error "make-unified-e2e-wave-policy: max-reqs must be in 1..256" max-reqs))
  (unless (and (> max-cands 0) (<= max-cands 4096) (<= max-cands vocab-size))
    (error "make-unified-e2e-wave-policy: max-cands out of range" max-cands))
  (unless (and (> k-top 0) (<= k-top 64) (<= k-top max-cands))
    (error "make-unified-e2e-wave-policy: k-top out of range" k-top))
  (make-UnifiedE2EWavePolicy
   vocab-size hidden-dim max-reqs max-cands k-top
   margin-tau-milli softcap audit-exact?))

(def (unified-e2e-wave-policy? x)
  (UnifiedE2EWavePolicy? x))

(def (unified-e2e-wave-caps)
  (e2e-cap-mask))

;; Coalesce per-request legal candidate ID lists into one ascending deduplicated
;; u32vector union `U` (`|U| <= vocab-size`, fail-closed on empty union).
(def (coalesce-active-subspace-union (req-cand-lists : :list) (vocab-size : :fixnum))
  (let ((seen (make-hash-table)))
    (for-each
      (lambda (lst)
        (for-each
          (lambda (id)
            (when (or (not (fixnum? id)) (< id 0) (>= id vocab-size))
              (error "coalesce-active-subspace-union: candidate id out of vocab range" id))
            (hash-put! seen id #t))
          lst))
      req-cand-lists)
    (let* ((keys (hash-keys seen))
           (n (length keys))
           (v (list->vector keys)))
      (when (= n 0)
        (error "coalesce-active-subspace-union: empty active subspace (fail-closed, 0 rows loaded)"))
      ;; Insertion sort ascending (fast for |U| <= 4096)
      (let loop ((i 1))
        (when (< i n)
          (let ((cur (vector-ref v i)))
            (let inner ((j (- i 1)))
              (if (and (>= j 0) (> (vector-ref v j) cur))
                  (begin (vector-set! v (+ j 1) (vector-ref v j))
                         (inner (- j 1)))
                  (vector-set! v (+ j 1) cur))))
          (loop (+ i 1))))
      (let ((out (make-u32vector n 0)))
        (let cloop ((i 0))
          (when (< i n)
            (u32vector-set! out i (vector-ref v i))
            (cloop (+ i 1))))
        out))))

(def (plan-unified-e2e-wave
      (pol : UnifiedE2EWavePolicy)
      (n-reqs : :fixnum)
      (seq-len : :fixnum)
      (cand-count : :fixnum)
      (tenant-domain : :fixnum))
  (unless (> tenant-domain 0)
    (error "plan-unified-e2e-wave: tenant-domain must be > 0" tenant-domain))
  (unless (and (> n-reqs 0) (<= n-reqs 256) (> seq-len 0) (<= (* n-reqs seq-len) 4096))
    (error "plan-unified-e2e-wave: invalid logical wave geometry" n-reqs seq-len))
  (let* ((vsz (UnifiedE2EWavePolicy-vocab-size pol))
         (audit? (UnifiedE2EWavePolicy-audit-exact? pol)))
    (when (<= cand-count 0)
      (error "plan-unified-e2e-wave: empty subspace rejected fail-closed"))
    (let* ((leaf-cut seq-len)
           (vocab-cut (/ (exact->inexact vsz) (exact->inexact cand-count)))
           (compound-cut (* (exact->inexact leaf-cut) vocab-cut)))
      (list (cons 'b-logical (* n-reqs seq-len))
            (cons 'b-leaf-tails n-reqs)
            (cons 'leaf-tail-cut-x leaf-cut)
            (cons 'vocab-subspace-cut-x vocab-cut)
            (cons 'compound-lmhead-cut-x compound-cut)
            (cons 'audit-exact? audit?)
            (cons 'expected-dirty-all? audit?)))))

(def (open-e2e-lmhead-ctx (pol : UnifiedE2EWavePolicy))
  (let ((h (e2e-head-open
            (UnifiedE2EWavePolicy-vocab-size pol)
            (UnifiedE2EWavePolicy-hidden-dim pol)
            (UnifiedE2EWavePolicy-max-reqs pol)
            (UnifiedE2EWavePolicy-max-cands pol))))
    (when (= h 0)
      (error "open-e2e-lmhead-ctx: native Q6_K LM-Head allocation failed"))
    h))

(def (close-e2e-lmhead-ctx! handle)
  (when (and (integer? handle) (> handle 0))
    (e2e-head-close! handle)))

(def (project-e2e-leaf-tails-sparse!
      handle
      (y-logical : :f32vector)
      (req-domains : :u32vector)
      (cand-ids : :u32vector)
      (n-reqs : :fixnum)
      (seq-len : :fixnum)
      (tenant-domain : :fixnum)
      (pol : UnifiedE2EWavePolicy))
  (let* ((cand-count (u32vector-length cand-ids))
         (t1-ids (make-u32vector n-reqs 0))
         (t1-s   (make-f32vector n-reqs 0.0))
         (t2-s   (make-f32vector n-reqs 0.0))
         (dmask  (make-u32vector 8 0))
         (f64-3  (make-f64vector 3 0.0))
         (u32-4  (make-u32vector 4 0))
         (cfg    (u32vector n-reqs seq-len tenant-domain cand-count
                            (UnifiedE2EWavePolicy-k-top pol)
                            (UnifiedE2EWavePolicy-margin-tau-milli pol)
                            (if (UnifiedE2EWavePolicy-audit-exact? pol) 1 0)))
         (rc (e2e-proj-sparse!
              handle y-logical req-domains cand-ids cfg
              (UnifiedE2EWavePolicy-softcap pol)
              t1-ids t1-s t2-s dmask f64-3 u32-4)))
    (unless (= rc 0)
      (error "project-e2e-leaf-tails-sparse!: native sparse LM-Head failed" rc))
    (list (cons 'top1-ids t1-ids)
          (cons 'top1-scores t1-s)
          (cons 'top2-scores t2-s)
          (cons 'dirty-mask dmask)
          (cons 'lmhead-ms (f64vector-ref f64-3 0))
          (cons 'bw-cut-x (f64vector-ref f64-3 1))
          (cons 'saved-dram-mib (f64vector-ref f64-3 2))
          (cons 'dirty-count (u32vector-ref u32-4 0))
          (cons 'clean-count (u32vector-ref u32-4 1))
          (cons 'nan-count (u32vector-ref u32-4 2))
          (cons 'isa-mode (u32vector-ref u32-4 3)))))

(def (project-e2e-leaf-tails-dense-ref!
      handle
      (x-rows : :f32vector)
      (n-rows : :fixnum)
      (pol : UnifiedE2EWavePolicy))
  (let* ((t1-ids (make-u32vector n-rows 0))
         (t1-s   (make-f32vector n-rows 0.0))
         (f64-2  (make-f64vector 2 0.0))
         (rc (e2e-proj-dense!
              handle x-rows n-rows
              (UnifiedE2EWavePolicy-k-top pol)
              (UnifiedE2EWavePolicy-softcap pol)
              t1-ids t1-s f64-2)))
    (unless (= rc 0)
      (error "project-e2e-leaf-tails-dense-ref!: native dense LM-Head ref failed" rc))
    (list (cons 'top1-ids t1-ids)
          (cons 'top1-scores t1-s)
          (cons 'lmhead-ms (f64vector-ref f64-2 0))
          (cons 'dram-read-mib (f64vector-ref f64-2 1)))))

(def (merge-e2e-cegar-clean-freeze!
      (fast-ids : :u32vector)
      (fast-scores : :f32vector)
      (verified-ids : :u32vector)
      (verified-scores : :f32vector)
      (dirty-mask : :u32vector)
      (n-reqs : :fixnum))
  (let* ((out-ids (make-u32vector n-reqs 0))
         (out-s   (make-f32vector n-reqs 0.0))
         (u32-1   (make-u32vector 1 0))
         (rc (e2e-merge-cegar!
              fast-ids fast-scores verified-ids verified-scores
              dirty-mask n-reqs out-ids out-s u32-1)))
    (unless (= rc 0)
      (error "merge-e2e-cegar-clean-freeze!: merge failed" rc))
    (list (cons 'final-ids out-ids)
          (cons 'final-scores out-s)
          (cons 'upgraded-count (u32vector-ref u32-1 0)))))

;; Whole-Layer Asynchronous Pipeline Overlap:
;; Runs `backbone-fn` (Metal 3 MoE Mega-Wave Ring on wave `w`) concurrently with
;; CPU ARM64 I8MM Active-Subspace Q6_K Sparse LM-Head on previous wave `prev-y`!
(def (execute-unified-e2e-overlapped!
      head-handle
      backbone-fn
      prev-y-logical
      (req-domains : :u32vector)
      (cand-ids : :u32vector)
      (n-reqs : :fixnum)
      (seq-len : :fixnum)
      (tenant-domain : :fixnum)
      (pol : UnifiedE2EWavePolicy))
  (let* ((head-th
          (and prev-y-logical
               (host-thread-spawn
                (lambda ()
                  (project-e2e-leaf-tails-sparse!
                   head-handle prev-y-logical req-domains cand-ids
                   n-reqs seq-len tenant-domain pol)))))
         (bb-res (backbone-fn))
         (head-res
          (if head-th
              (host-thread-join! head-th)
              (project-e2e-leaf-tails-sparse!
               head-handle (cdr (assq 'y-out bb-res)) req-domains cand-ids
               n-reqs seq-len tenant-domain pol))))
    (list (cons 'backbone bb-res)
          (cons 'head head-res))))
