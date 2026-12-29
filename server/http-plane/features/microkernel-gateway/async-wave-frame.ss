;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Explicit-Frame Execution Helpers, Slot Layout & Single-Shot Live
;;; ADR-0113 ARM64 I8MM Q6_K Sparse LM-Head / CEGAR Bridge
;;; (`server/http-plane/features/microkernel-gateway/async-wave-frame.ss`, ADR-0131 / REQ-SEAL-3).
;;;
;;; Extracted from `server/http-plane/features/microkernel-gateway/async-microkernel-wave.ss` (`760L -> ~485L`)
;;; to keep every `server/http-plane/features/microkernel-gateway/` module strictly under `600L` with zero
;;; circular imports and zero ASCII digits in module filenames. Re-exported
;;; transparently by `async-microkernel-wave.ss`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime
                 e2e-head-open
                 e2e-head-close!
                 e2e-proj-sparse!
                 e2e-merge-cegar!)
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-sync
        :tao3k/kontinuum/runtime/residency/microkernel-cogov-async-policy
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/subspace-wavefront/wavefront
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel)

(export (struct-out async-wave-slot)
        run-adr0113-sparse-q6k-cegar-step!
        u32-or-list->first-n
        release-explicit-frame-slot!
        count-leaked-explicit-frames-in-table
        run-async-wave-stage-four
        resume-explicit-frame-capsule!)

;;; =========================================================================
;;; 1. Live ADR-0113 ARM64 I8MM Q6_K Sparse LM-Head & CEGAR Merge Adapter
;;; =========================================================================

;; Executes REAL C11 ARM64 I8MM fused `RMSNorm -> Q8_0` + sparse `Q6_K` `LM-Head`
;; projection on `ADR-0121` active-subspace candidate `u32vector` with guaranteed
;; resource cleanup (`c-kont-e2e-head-close`) and optional CEGAR merge verification.
(def (run-adr0113-sparse-q6k-cegar-step!
       (vocab-size : :fixnum)
       (hidden-dim : :fixnum)
       (y-logical-f32 : :f32vector)
       (req-domains-u32 : :u32vector)
       (cand-ids-u32 : :u32vector)
       (n-reqs : :fixnum)
       (seq-len : :fixnum)
       (tenant-u32 : :integer)
       k-top: (k-top 1)
       margin-tau-milli: (marg-tau +default-cegar-margin-tau-milli+)
       softcap: (softcap 0.0)
       audit-exact?: (audit-exact? #f)
       verify-ids-u32: (ver-ids #f)
       verify-scores-f32: (ver-s #f))
  (let ((cc (u32vector-length cand-ids-u32))
        (need-f32 (fx* n-reqs (fx* seq-len hidden-dim))))
    (cond
     ((or (not (integer? tenant-u32)) (not (exact? tenant-u32))
          (<= tenant-u32 0) (> tenant-u32 #xFFFFFFFF))
      (values #f 403 "forbidden-tenant-u32-out-of-range"))
     ((or (fx<= vocab-size 0) (fx> vocab-size 262144)
          (fx< hidden-dim 256) (not (fx= (fxand hidden-dim 255) 0))
          (fx<= n-reqs 0) (fx> n-reqs 256) (fx<= seq-len 0)
          (fx<= cc 0) (fx> cc 4096) (fx> cc vocab-size)
          (fx<= k-top 0) (fx> k-top cc)
          (not (fx= (u32vector-length req-domains-u32) n-reqs))
          (fx< (f32vector-length y-logical-f32) need-f32))
      (values #f 400 "invalid-adr0113-sparse-head-params"))
     (else
      (let ((h (e2e-head-open vocab-size hidden-dim n-reqs cc)))
        (if (or (not (integer? h)) (<= h 0))
          (values #f 503 "adr0113-head-open-failed")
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
                (e2e-head-close! h)
                (values #f 500 (error-message e)))
              (lambda ()
                (let ((rc (e2e-proj-sparse!
                            h y-logical-f32 req-domains-u32 cand-ids-u32
                            cfg softcap t1-ids t1-s t2-s dmask f64-3 u32-4)))
                  (e2e-head-close! h)
                  (if (not (= rc 0))
                    (values #f 422 (hash ("error" "adr0113-proj-sparse-failed") ("rc" rc)))
                    (let ((merged-info
                            (if (and (u32vector? ver-ids) (f32vector? ver-s)
                                     (fx= (u32vector-length ver-ids) n-reqs)
                                     (fx= (u32vector-length ver-ids) (f32vector-length ver-s)))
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
                                    ("cegar_merge" merged-info)))))))))))))))

;;; =========================================================================
;;; 2. Async Wave Slot & Stackless Explicit-Frame Execution Helpers
;;; =========================================================================

(defstruct async-wave-slot
  (wave-id trap-id domain-tag policy-seal state pin-mode deadline-tick
   s-target-f32 staged-s-f32 h-out-target-f32 staged-h-f32
   target-layer graft-adapter gov-plan fk-box dp-box
   s1-res s2-pred s2-disp suspend-mode resume-frame)
  final: #t)

(def (u32-or-list->first-n xs (n : :fixnum))
  (if (u32vector? xs)
    (let ((lim (min n (u32vector-length xs))))
      (let lp ((i 0) (acc '()))
        (if (fx>= i lim) (reverse acc) (lp (fx+ i 1) (cons (u32vector-ref xs i) acc)))))
    (let lp ((cur xs) (k n) (acc '()))
      (if (or (null? cur) (fx<= k 0)) (reverse acc) (lp (cdr cur) (fx- k 1) (cons (car cur) acc))))))

;; Releases any parked explicit-frame atomic-box on `sl` (caller MUST hold wave-table mutex).
;; Returns `#t` strictly iff a live atomic-box was settled so the caller increments telemetry.
(def (release-explicit-frame-slot! (sl : async-wave-slot)) => :boolean
  (if (eq? sl.suspend-mode 'explicit-frame)
    (let ((fbox sl.resume-frame))
      (if (atomic-box? fbox)
        (begin
          (atomic-box-swap! fbox #f (memory-order acquire-release))
          (set! sl.resume-frame #f)
          #t)
        #f))
    #f))

;; Live runtime scan counting any settled explicit-frame slot still retaining a box.
(def (count-leaked-explicit-frames-in-table slots-ht) => :fixnum
  (let ((leaked 0))
    (hash-for-each
      (lambda (_wid sl)
        (when (and (eq? (async-wave-slot-suspend-mode sl) 'explicit-frame)
                   (not (eq? (async-wave-slot-state sl) 'suspended))
                   (not (eq? (async-wave-slot-state sl) 'resuming))
                   (async-wave-slot-resume-frame sl))
          (set! leaked (fx+ leaked 1))))
      slots-ht)
    leaked))

;; Shared Stage-4 active-subspace narrow + wavefront branch evaluation for both
;; `'srfi226` and `'explicit-frame` resumption paths.
(def (run-async-wave-stage-four vocab-size scope-ids deny-ids named-oracles
                                wf-dispatch fk-box dp-box syntax-ids eff-w
                                score-fn staged-h gov-plan resume-val)
  (let* ((s4-branch-fn
           (lambda (b-in)
             (let ((b-out (hash-copy b-in)))
               (hash-put! b-out "resumed_from_trap" #t)
               (hash-put! b-out "trap_resume_val" (and (hash-table? resume-val) #t))
               (hash-put! b-out "graded_k" (hash-get gov-plan "effective_graded_k"))
               (hash-put! b-out "precision_mode" (hash-get gov-plan "precision_mode"))
               b-out)))
         (s4-hdls
           (list (make-subspace-narrow-effect-handler
                   vocab-size scope-ids: scope-ids deny-ids: deny-ids)
                 (if (eq? wf-dispatch 'tail-direct)
                   (make-tail-wavefront-fork-handler
                     named-oracles branch-fn: s4-branch-fn)
                   (make-multishot-wavefront-fork-handler
                     named-oracles
                     forked-count-box: fk-box
                     disposed-count-box: dp-box)))))
    (with-oopp-effect-policy
      s4-hdls
      (lambda ()
        (let ((rn (perform! +emmu-effect-subspace-narrow+ (list syntax-ids))))
          (if (not (and (hash-table? rn) (hash-get rn "ok")))
            (hash ("ok" #f) ("status" (or (hash-get rn "status") 422))
                  ("stage" "subspace-narrow") ("detail" rn))
            (let* ((capped (u32-or-list->first-n (hash-get rn "cand_ids") eff-w))
                   (scored (map (lambda (tid) (cons tid (score-fn tid staged-h))) capped)))
              (if (eq? wf-dispatch 'tail-direct)
                (perform! +emmu-effect-wavefront-fork+ scored)
                (s4-branch-fn (perform! +emmu-effect-wavefront-fork+ scored))))))))))

;; Cross-thread Actor-Fanout stackless resume for `'explicit-frame` slots (`ADR-0130`):
;; unpacks & verifies double-sealed `KLTC` v1 binary capsule and executes latent
;; graft BEFORE consuming the single-use boxed Stage-4 closure.
(def (resume-explicit-frame-capsule! (env : epistemic-microkernel-env)
                                     (sl : async-wave-slot)
                                     (capsule-u8 : :u8vector)
                                     (h-base-f32 : :f32vector)
                                     req-domain
                                     (req-policy : :string)
                                     alpha
                                     max-norm)
  (let ((exp-dom  (async-wave-slot-domain-tag sl))
        (exp-pol  (async-wave-slot-policy-seal sl))
        (src-mod  (epistemic-microkernel-env-src-model env))
        (dst-mod  (epistemic-microkernel-env-dst-model env))
        (adp      (async-wave-slot-graft-adapter sl))
        (staged-h (async-wave-slot-staged-h-f32 sl)))
    (let-values (((uok ucode cap-or-err)
                  (unpack-latent-capsule-u8 capsule-u8 exp-dom src-mod dst-mod exp-pol)))
      (if (not uok)
        (let ((e (if (hash-table? cap-or-err) (hash-copy cap-or-err) (hash ("error" cap-or-err)))))
          (hash-put! e "trap_id" #f)
          (hash-put! e "resumed" #f)
          (list #f ucode e))
        (let-values (((pok pcode prep)
                      (project-and-graft-latent-batch!
                        adp cap-or-err h-base-f32 staged-h req-domain req-policy
                        alpha: alpha max-norm: max-norm)))
          (if (not pok)
            (let ((e (if (hash-table? prep) (hash-copy prep) (hash ("error" prep)))))
              (hash-put! e "trap_id" #f)
              (hash-put! e "resumed" #f)
              (list #f pcode e))
            (let* ((fbox (async-wave-slot-resume-frame sl))
                   (fn   (and (atomic-box? fbox) (atomic-box-swap! fbox #f (memory-order acquire-release)))))
              (if (not (procedure? fn))
                (list #f 409 (hash ("error" "explicit-frame-already-settled")
                                   ("trap_id" #f) ("resumed" #f)))
                (let* ((was-watch? (eq? (async-wave-slot-pin-mode sl) 'watch-only))
                       (rval (hash ("trap_id" #f)
                                   ("h_grafted" staged-h)
                                   ("graft_report" prep)
                                   ("reattached_pin" was-watch?)
                                   ("suspend_mode" "explicit-frame")
                                   ("json_bytes_emitted" 0)
                                   ("reprefill_tokens" 0)))
                       (exn-box (make-atomic-box #f))
                       (k-res (with-catch
                                (lambda (e) (atomic-box-set! exn-box e (memory-order release)) '%frame-resume-exn)
                                (lambda () (fn rval)))))
                  (if (eq? k-res '%frame-resume-exn)
                    (list #f 500 (hash ("error" "explicit-frame-continuation-raised")
                                       ("message" (error-message (atomic-box-ref exn-box (memory-order acquire))))
                                       ("trap_id" #f) ("resumed" #f)))
                    (list #t 200 (hash ("trap_id" #f)
                                       ("resumed" #t)
                                       ("reattached_pin" was-watch?)
                                       ("suspend_mode" "explicit-frame")
                                       ("result" k-res)))))))))))))
