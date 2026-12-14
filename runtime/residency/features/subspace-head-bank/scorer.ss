;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Resident Sparse Q6_K CEGAR Step & Wavefront Scorer
;;; (`runtime/residency/features/subspace-head-bank/scorer.ss`).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/runtime/substrate-bridge/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler
        :tao3k/kontinuum/runtime/residency/microkernel-serving-governor
        :tao3k/kontinuum/runtime/residency/subspace-head-bank-policy
        "./bank.ss")

(export run-resident-sparse-q6k-cegar-step!
        make-resident-wavefront-scorer)

(def (%with-scorer-bank-lock (bk : i8mm-head-bank) thunk)
  (with-completion-fifo-gate (i8mm-head-bank-mu bk) (thunk)))

(def (run-resident-sparse-q6k-cegar-step!
       (bk : i8mm-head-bank)
       (vocab-size : :fixnum)
       (hidden-dim : :fixnum)
       (y-logical-f32 : :f32vector)
       (req-domains-u32 : :u32vector)
       (cand-ids-u32 : :u32vector)
       (n-reqs : :fixnum)
       (seq-len : :fixnum)
       tenant-u32
       k-top: (k-top 1)
       margin-tau-milli: (marg-tau 250)
       softcap: (softcap 0.0)
       audit-exact?: (audit-exact? #f)
       verify-ids-u32: (ver-ids #f)
       verify-scores-f32: (ver-s #f)
       alloc-max-reqs: (alloc-mr #f)
       alloc-max-cands: (alloc-mc #f)
       budget-bytes: (budget-bytes #f))
  (let ((cc (u32vector-length cand-ids-u32))
        (need-f32 (fx* n-reqs (fx* seq-len hidden-dim))))
    (cond
     ((not (valid-u32-tenant-domain? tenant-u32))
      (%with-scorer-bank-lock bk
        (lambda ()
          (i8mm-head-bank-reject-403-set! bk (fx+ (i8mm-head-bank-reject-403 bk) 1))))
      (values #f 403 "forbidden-tenant-u32-out-of-range"))
     ((or (not (valid-i8mm-head-shape? vocab-size hidden-dim n-reqs cc))
          (fx<= seq-len 0)
          (> (* n-reqs seq-len) +head-bank-max-logical-limit+)
          (fx<= k-top 0) (fx> k-top cc)
          (not (fx= (u32vector-length req-domains-u32) n-reqs))
          (fx< (f32vector-length y-logical-f32) need-f32))
      (%with-scorer-bank-lock bk
        (lambda ()
          (i8mm-head-bank-reject-400-set! bk (fx+ (i8mm-head-bank-reject-400 bk) 1))))
      (values #f 400 "invalid-resident-subspace-head-params"))
     (else
      (let-values (((aok? acode lease-or-err)
                    (i8mm-head-bank-acquire!
                      bk tenant-u32 vocab-size hidden-dim n-reqs cc
                      alloc-max-reqs: alloc-mr
                      alloc-max-cands: alloc-mc
                      budget-bytes: budget-bytes)))
        (if (not aok?)
          (values #f acode lease-or-err)
          (let ((t1-ids (make-u32vector n-reqs 0))
                (t1-s   (make-f32vector n-reqs 0.0))
                (t2-s   (make-f32vector n-reqs 0.0))
                (dmask  (make-u32vector 8 0))
                (f64-3  (make-f64vector 3 0.0))
                (u32-4  (make-u32vector 4 0))
                (cfg    (u32vector n-reqs seq-len tenant-u32
                                   cc k-top marg-tau (if audit-exact? 1 0))))
            (with-catch
              (lambda (e)
                (i8mm-head-bank-release! bk lease-or-err)
                (values #f 500 (error-message e)))
              (lambda ()
                (let ((rc (e2e-proj-sparse!
                            (i8mm-head-lease-handle lease-or-err)
                            y-logical-f32 req-domains-u32 cand-ids-u32
                            cfg softcap t1-ids t1-s t2-s dmask f64-3 u32-4)))
                  (i8mm-head-bank-release! bk lease-or-err)
                  (if (not (= rc 0))
                    (values #f 422 (hash ("error" "subspace-head-proj-sparse-failed") ("rc" rc)))
                    (let ((merged-info
                            (if (and (u32vector? ver-ids) (f32vector? ver-s)
                                     (fx= (u32vector-length ver-ids) n-reqs)
                                     (fx= (f32vector-length ver-s) n-reqs))
                              (let ((o-ids (make-u32vector n-reqs 0))
                                    (o-s   (make-f32vector n-reqs 0.0))
                                    (u1    (make-u32vector 1 0)))
                                (let ((mrc (e2e-merge-cegar!
                                             t1-ids t1-s ver-ids ver-s dmask n-reqs o-ids o-s u1)))
                                  (hash ("merge_rc" mrc)
                                        ("out_ids_u32" o-ids)
                                        ("out_scores_f32" o-s)
                                        ("replaced_dirty" (u32vector-ref u1 0)))))
                              #f)))
                      (values #t 200
                              (hash ("top1_ids_u32" t1-ids)
                                    ("top1_scores_f32" t1-s)
                                    ("top2_scores_f32" t2-s)
                                    ("dirty_mask_u32" dmask)
                                    ("lmhead_ms" (f64vector-ref f64-3 0))
                                    ("bw_cut_x" (f64vector-ref f64-3 1))
                                    ("saved_dram_mib" (f64vector-ref f64-3 2))
                                    ("dirty_count" (u32vector-ref u32-4 0))
                                    ("clean_count" (u32vector-ref u32-4 1))
                                    ("nan_count" (u32vector-ref u32-4 2))
                                    ("isa_mode" (u32vector-ref u32-4 3))
                                    ("audit_exact" (if audit-exact? #t #f))
                                    ("cache_hit" (i8mm-head-lease-cache-hit? lease-or-err))
                                    ("slot_id" (i8mm-head-lease-slot-id lease-or-err))
                                    ("lease_gen" (i8mm-head-lease-gen lease-or-err))
                                    ("cegar_merge" merged-info)))))))))))))))

(def (%bank-embed-hidden-f32 (src : :f32vector) (hidden-dim : :fixnum))
  (let ((sn (f32vector-length src))
        (dst (make-f32vector hidden-dim 0.0)))
    (if (fx= sn 0)
      (values #f dst)
      (let lp ((i 0))
        (if (fx>= i hidden-dim)
          (values #t dst)
          (let ((v (f32vector-ref src (fxmodulo i sn))))
            (if (not (finite? v))
              (values #f dst)
              (begin
                (f32vector-set! dst i v)
                (lp (fx+ i 1))))))))))

(def (%bank-u32vec-all-below? (v : :u32vector) (limit : :fixnum))
  (let ((n (u32vector-length v)))
    (let lp ((i 0))
      (cond ((fx>= i n) #t)
            ((>= (u32vector-ref v i) limit) #f)
            (else (lp (fx+ i 1)))))))

(def (%bank-u32vec-rank (v : :u32vector) (tid : :integer))
  (let ((n (u32vector-length v)))
    (let lp ((i 0))
      (cond ((fx>= i n) n)
            ((= (u32vector-ref v i) tid) i)
            (else (lp (fx+ i 1)))))))

;; Builds a per-wave `(score-fn tid staged-h)` backed by the persistent
;; resident `i8mm-head-bank`, amortizing handle opens across waves and
;; honoring optional `budget-bytes:`.
;; Returns `(values #t 200 score-fn stats-fn)` or `(values #f code error-reason)`.
(def (make-resident-wavefront-scorer
       (bk : i8mm-head-bank)
       (vocab-size : :fixnum)
       (hidden-dim : :fixnum)
       (cand-ids-u32 : :u32vector)
       tenant-u32
       k-top: (k-top 2)
       margin-tau-milli: (marg-tau 250)
       softcap: (softcap 0.0)
       audit-exact?: (audit-exact? #f)
       verify-ids-u32: (ver-ids #f)
       verify-scores-f32: (ver-s #f)
       alloc-max-reqs: (alloc-mr #f)
       alloc-max-cands: (alloc-mc #f)
       budget-bytes: (budget-bytes #f))
  (let ((cc (u32vector-length cand-ids-u32)))
    (let-values (((vok? vcode vmsg)
                  (validate-i8mm-head-request
                    tenant-u32 vocab-size hidden-dim
                    (if alloc-mr (max 1 alloc-mr) 1)
                    (if alloc-mc (max cc alloc-mc) cc))))
      (cond
       ((not vok?) (values #f vcode vmsg))
       ((not (%bank-u32vec-all-below? cand-ids-u32 vocab-size))
        (values #f 400 "candidate-id-exceeds-vocab-size"))
       ((and budget-bytes (or (not (integer? budget-bytes)) (not (exact? budget-bytes)) (< budget-bytes 0)))
        (values #f 400 "invalid-head-bank-budget-bytes"))
       (else
        (let* ((eff-k    (fxmax 1 (fxmin k-top cc)))
               (mu       (make-completion-fifo-gate 'resident-subspace-head-scorer))
               (doms     (u32vector tenant-u32))
               (cached   (make-atomic-box #f))
               (c11-cnt  (make-atomic-fxbox 0))
               (tok-cnt  (make-atomic-fxbox 0))
               (last-err (make-atomic-box #f)))
          (def (%ensure-eval! (staged-h : :f32vector))
            (or (atomic-box-ref cached (memory-order acquire))
                (with-completion-fifo-gate mu
                  (or (atomic-box-ref cached (memory-order acquire))
                      (let-values (((eok? y-f32) (%bank-embed-hidden-f32 staged-h hidden-dim)))
                        (if (not eok?)
                          (begin
                            (atomic-box-set! last-err "non-finite-or-empty-staged-hidden" (memory-order release))
                            #f)
                          (let-values (((ok? code rep)
                                        (run-resident-sparse-q6k-cegar-step!
                                          bk vocab-size hidden-dim y-f32 doms cand-ids-u32
                                          1 1 tenant-u32
                                          k-top: eff-k margin-tau-milli: marg-tau
                                          softcap: softcap audit-exact?: audit-exact?
                                          verify-ids-u32: ver-ids verify-scores-f32: ver-s
                                          alloc-max-reqs: alloc-mr alloc-max-cands: alloc-mc
                                          budget-bytes: budget-bytes)))
                            (atomic-fxbox-fetch-add! c11-cnt 1 (memory-order relaxed))
                            (if (not ok?)
                              (begin
                                (atomic-box-set! last-err (list code rep) (memory-order release))
                                #f)
                              (let* ((t1-id  (u32vector-ref (hash-get rep "top1_ids_u32") 0))
                                     (t1-sc  (f32vector-ref (hash-get rep "top1_scores_f32") 0))
                                     (t2-sc  (f32vector-ref (hash-get rep "top2_scores_f32") 0))
                                     (mg     (hash-get rep "cegar_merge"))
                                     (mg-ok? (and (hash-table? mg) (= (hash-get mg "merge_rc") 0)))
                                     (fin-id (if mg-ok? (u32vector-ref (hash-get mg "out_ids_u32") 0) t1-id))
                                     (fin-sc (if mg-ok? (f32vector-ref (hash-get mg "out_scores_f32") 0) t1-sc))
                                     (base2  (if (finite? t2-sc) (min t2-sc (- fin-sc 0.01)) (- fin-sc 0.05)))
                                     (snap   (hash ("ok" #t)
                                                   ("c11_top1_id" t1-id)
                                                   ("final_top1_id" fin-id)
                                                   ("final_top1_score" fin-sc)
                                                   ("base_runner_up" base2)
                                                   ("dirty_count" (hash-get rep "dirty_count"))
                                                   ("clean_count" (hash-get rep "clean_count"))
                                                   ("nan_count" (hash-get rep "nan_count"))
                                                   ("isa_mode" (hash-get rep "isa_mode"))
                                                   ("lmhead_ms" (hash-get rep "lmhead_ms"))
                                                   ("bw_cut_x" (hash-get rep "bw_cut_x"))
                                                   ("cache_hit" (hash-get rep "cache_hit"))
                                                   ("slot_id" (hash-get rep "slot_id"))
                                                   ("lease_gen" (hash-get rep "lease_gen"))
                                                   ("cegar_replaced_dirty"
                                                    (if mg-ok? (hash-get mg "replaced_dirty") 0))
                                                   ("tenant_u32" tenant-u32))))
                                (atomic-box-set! cached snap (memory-order release))
                                snap)))))))))
          (def (score-fn tid staged-h)
            (let ((snap (%ensure-eval! staged-h)))
              (atomic-fxbox-fetch-add! tok-cnt 1 (memory-order relaxed))
              (if (not snap)
                (error "resident-subspace-wavefront-scorer-failed"
                       (atomic-box-ref last-err (memory-order acquire)))
                (let ((fid (hash-get snap "final_top1_id"))
                      (fsc (hash-get snap "final_top1_score"))
                      (b2  (hash-get snap "base_runner_up")))
                  (if (= tid fid)
                    (if (finite? fsc) fsc 0.0)
                    (let* ((rk (%bank-u32vec-rank cand-ids-u32 tid))
                           (sc (- b2 (* 0.001 (+ rk 1)))))
                      (if (finite? sc) sc -1.0)))))))
          (def (stats-fn)
            (let ((snap (atomic-box-ref cached (memory-order acquire))))
              (hash ("c11_calls"     (atomic-fxbox-ref c11-cnt (memory-order acquire)))
                    ("tokens_scored" (atomic-fxbox-ref tok-cnt (memory-order acquire)))
                    ("evaluated"     (and snap #t))
                    ("last_error"    (atomic-box-ref last-err (memory-order acquire)))
                    ("snapshot"      snap))))
          (values #t 200 score-fn stats-fn)))))))
