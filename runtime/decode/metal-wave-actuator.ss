;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Zero-Graph Hardware Adapter for the Backend-Agnostic `WaveActuator.`
;;; Protocol (`runtime/decode/metal-wave-actuator.ss`).
;;;
;;; Drives `gpu-program` (100% pure Scheme IR & wave state) over the minimal
;;; blind GPU device/buffer/PSO/tape FFI (`csrc/ffi-gpu-device.ss`), with
;;; optional adaptive `0-ULP` Pillar 1 (`ExactBitplaneLmHeadPruner.`) dispatch.

(import (only-in :clan/poo/object .o .@ .call)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/host-os-probe host-os-telemetry-u64!)
        :tao3k/kontinuum/std/algorithms/spherical-cone-gumbel
        :tao3k/kontinuum/runtime/emmu-kv/shortlist
        "device-program.ss"
        "platform-profile.ss"
        "continuation-batch.ss"
        "graph-dispatch-encoder.ss"
        "geometric-wave-horizon.ss"
        "exact-lmhead-pruner.ss")

(export
  make-metal-tape-encoder
  make-metal-wave-actuator
  make-metal-draft-shortlist-toggle
  make-metal-continuation-forward-fn
  metal-process-major-page-faults
  gpu-prog-prewarm-dyadic-waves!
  gpu-prog-run-step!
  gpu-prog-sync-forced-span!)

(def (%make-fresh-metal-tape-encoder prog policy)
  (new-graph-tape-encoder
    (gpu-prog-op-count prog)
    (lambda (idx out) (gpu-prog-read-op prog idx out))
    (lambda (lib fn sk ht tt hb b64) (gpu-prog-resolve-pso! prog lib fn sk ht tt hb b64))
    (lambda (tape nd mr) (gpu-prog-submit-tape! prog tape nd mr))
    (lambda (ws4) (gpu-prog-wave-state! prog ws4))
    policy
    (lambda () (gpu-prog-runtime-bufs prog))))

;; Single-authority shared encoder per `gpu-program` for canonical `DispatchPolicy.`
;; (dedicated isolated encoder only when a caller supplies a custom policy override).
(def (make-metal-tape-encoder prog (policy DispatchPolicy.))
  (if (eq? policy DispatchPolicy.)
    (or (gpu-prog-shared-tape-encoder! prog (lambda () (%make-fresh-metal-tape-encoder prog policy)))
        (%make-fresh-metal-tape-encoder prog policy))
    (%make-fresh-metal-tape-encoder prog policy)))

(def (metal-process-major-page-faults)
  (let ((buf (make-u64vector 12 0)))
    (if (fx= (host-os-telemetry-u64! buf) 1)
      (u64vector-ref buf 11)
      0)))

(register-process-majflt-probe! metal-process-major-page-faults)

(def (%s32->list vec n)
  (let lp ((i 0) (acc '()))
    (if (>= i n) (reverse acc) (lp (+ i 1) (cons (s32vector-ref vec i) acc)))))

;; Pure-Scheme single-token step (`temp = 0.0`: 0-ULP greedy via blind tape or
;; optional adaptive Pillar 1 `ExactBitplaneLmHeadPruner.`; `temp > 0.0`: exact
;; Gumbel-Max over logits read from UMA buffer).
(def (gpu-prog-run-step! prog tenc tok temp seed meta4 (pruner #f)
                         (tok1-opt #f) (out1-opt #f) (st4-opt #f))
  (let* ((nops (gpu-prog-op-count prog))
         (p0   (gpu-prog-pos prog))
         (tok1 (if tok1-opt (begin (s32vector-set! tok1-opt 0 tok) tok1-opt) (make-s32vector 1 tok)))
         (out1 (if out1-opt (begin (s32vector-set! out1-opt 0 -1) out1-opt) (make-s32vector 1 -1)))
         (st4  (or st4-opt (make-u32vector 4 0)))
         (t-fl (exact->inexact temp))
         (use-p? (and pruner (fl<= t-fl 0.0)
                      (< (graph-tape-encoder-shortlist-buf-id tenc) 0)))
         (rc0  (gpu-prog-begin-wave! prog tok1 1 0 #f))
         (tkt  (if (= rc0 0)
                 (if use-p?
                   (begin
                     (graph-tape-submit-range! tenc 0 (- nops 1) 1 p0 0 0)
                     (exact-lmhead-pruner-submit! pruner 1 0.0 0))
                   (graph-tape-submit-range! tenc 0 nops 1 p0 1 0))
                 -1))
         (rc1  (if (>= tkt 0) (gpu-prog-wait-ticket! prog tkt) -1))
         (rc2  (if (= rc1 0) (gpu-prog-end-wave! prog 1 1 1 out1 st4) -1)))
    (if (not (= rc2 0))
      -1
      (let ((chosen
              (if (fl<= t-fl 0.0)
                (s32vector-ref out1 0)
                ;; Exact pure-Scheme Gumbel-Max fallback when T > 0
                (let* ((V (gpu-prog-vocab-size prog))
                       (lb (gpu-program-out-logits-buf prog)))
                  (if (or (<= V 0) (< lb 0))
                    (s32vector-ref out1 0)
                    (let ((logits (make-f32vector V 0.0)))
                      (gpu-prog-read-f32! prog lb 0 logits V)
                      (let lp ((v 0) (st seed) (bv 0) (bs -inf.0))
                        (if (>= v V) bv
                          (let-values (((u ns) (splitmix64-uniform-open01 st)))
                            (let ((sc (fl+ (f32vector-ref logits v) (gumbel-sample-max 1 t-fl u))))
                              (if (fl> sc bs) (lp (+ v 1) ns v sc) (lp (+ v 1) ns bv bs))))))))))))
        (u32vector-set! meta4 0 chosen)
        (u32vector-set! meta4 1 (u32vector-ref st4 0))
        (u32vector-set! meta4 2 (u32vector-ref st4 1))
        (u32vector-set! meta4 3 (u32vector-ref st4 2))
        0))))

;; Single-wave coalesced KV/GDN/PLE prefix sync for Tier-0/L0 silent forced spans.
;; Ingests `toks-s32[0..n)` (`1 <= n <= 64`) in ONE GPU wave (`save_rec = 0`, zero
;; snapshot/restore overhead). When `run-lmhead = 0` (intermediate forced chunks),
;; skips `lm_head` completely (`0 B` LM-Head DRAM traffic!) and returns `0`; when
;; `run-lmhead = 1` (final chunk before bifurcation), returns the exact 0-ULP
;; next-token argmax at slot `n - 1` (or `-1` on hardware error/NaN).
(def (gpu-prog-sync-forced-span! prog tenc (toks-s32 : :s32vector) (n : :fixnum)
                                 (run-lmhead : :fixnum := 1)) => :fixnum
  (if (or (fx<= n 0) (fx> n 64))
    -1
    (let* ((nops (gpu-prog-op-count prog))
           (p0   (gpu-prog-pos prog))
           (lm?  (not (fx= run-lmhead 0)))
           (outn (if lm? (make-s32vector n -1) #f))
           (st4  (make-u32vector 4 0))
           (rc0  (gpu-prog-begin-wave! prog toks-s32 n 0 #f))
           (tkt  (if (= rc0 0) (graph-tape-submit-range! tenc 0 nops n p0 run-lmhead 0) -1))
           (rc1  (if (>= tkt 0) (gpu-prog-wait-ticket! prog tkt) -1))
           (rc2  (if (= rc1 0) (gpu-prog-end-wave! prog n run-lmhead 1 outn st4) -1)))
      (if (and (= rc2 0) (= (u32vector-ref st4 0) 0))
        (if lm? (s32vector-ref outn (fx- n 1)) 0)
        -1))))

;; Online adaptive survivor-rate monitor: disables Pillar 1 automatically if an
;; anisotropic model exceeds 16% vocab survivors for 2 consecutive waves.
(def (%check-pruner-health! prn enabled-box streak-box)
  (let* ((st   (exact-lmhead-pruner-last-stats prn))
         (ovf  (cdr (assq 'overflow-full st)))
         (surv (cdr (assq 'survivors st)))
         (V    (max 1 (cdr (assq 'vocab-size st)))))
    (if (or ovf (> (* surv 100) (* V 16)))
      (let ((ns (+ (unbox streak-box) 1)))
        (set-box! streak-box ns)
        (when (>= ns 2)
          (set-box! enabled-box #f)))
      (set-box! streak-box 0))))

(def (make-metal-wave-actuator prog (profile UnifiedAmxProfile.) (policy DispatchPolicy.))
  (let ((bid        (.@ profile backend-id))
        (tenc       (make-metal-tape-encoder prog policy))
        (nops       (gpu-prog-op-count prog))
        (prn-box    (box #f))
        (prn-on?    (box #f))
        (prn-seeded?(box #f))
        (prn-streak (box 0))
        (prn-ran?   (box #f))
        (step-tok1  (make-s32vector 1 0))
        (step-out1  (make-s32vector 1 -1))
        (step-st4   (make-u32vector 4 0)))
    (make-custom-wave-actuator
      profile
      (.o
        tape-encoder:      tenc
        inline-recur-snap?: #t
        .enable-exact-lmhead-pruner!:
          (lambda ()
            (let ((p (or (unbox prn-box) (exact-lmhead-pruner-create prog))))
              (if p
                (begin
                  (set-box! prn-box p)
                  (set-box! prn-on? #t)
                  (set-box! prn-streak 0)
                  #t)
                #f)))
        .disable-exact-lmhead-pruner!:
          (lambda () (set-box! prn-on? #f))
        .update-lmhead-seeds!:
          (lambda (tok-list)
            (let ((p (unbox prn-box)))
              (when (and p (pair? tok-list))
                (exact-lmhead-pruner-update-seeds! p tok-list)
                (set-box! prn-seeded? #t))))
        .pruner-stats:
          (lambda ()
            (let ((p (unbox prn-box)))
              (and p (cons (cons 'active? (unbox prn-on?))
                           (exact-lmhead-pruner-last-stats p)))))
        .set-shortlist!:   (lambda (buf-id sl-len) (graph-tape-set-shortlist! tenc buf-id sl-len))
        .clear-shortlist!: (lambda () (graph-tape-clear-shortlist! tenc))
        .op-count:         (lambda () nops)
        .op-kind:          (lambda (idx) (gpu-prog-op-kind prog idx))
        .pos:              (lambda () (gpu-prog-pos prog))
        .set-pos!:         (lambda (np) (gpu-prog-set-pos! prog np))
        .max-seq:          (lambda () (gpu-prog-max-seq prog))
        .has-recurrent?:   (lambda () (gpu-prog-has-recurrent? prog))
        .has-ple?:         (lambda () (gpu-prog-has-ple? prog))
        .begin-wave!:      (lambda (toks n save-rec plan-u8 _epoch)
                             (let ((p (and (unbox prn-on?) (unbox prn-box))))
                               (when (and p (>= n 1) (<= n 4))
                                 (exact-lmhead-pruner-update-seeds! p (%s32->list toks n))
                                 (when (>= n 2) (set-box! prn-seeded? #t))))
                             (gpu-prog-begin-wave! prog toks n save-rec plan-u8))
        .stage-h2d!:       (lambda (_toks _n _plan-u8 epoch)
                             (make-wave-ticket bid 0 epoch))
        .poll-dma:         (lambda (dma-tk expected-epoch)
                             (ticket-matches-actuator? dma-tk bid expected-epoch))
        .wait-dma!:        (lambda (dma-tk expected-epoch)
                             (let ((v (ticket-matches-actuator? dma-tk bid expected-epoch)))
                               (if (= v +ticket-completed+) 0 v)))
        .submit-op-range!: (lambda (lo hi bn bp lm akb epoch)
                             (let ((p (and (unbox prn-on?) (unbox prn-seeded?) (unbox prn-box))))
                               (if (and p (= lm 1) (= hi nops) (>= bn 1) (<= bn 4)
                                        (< (graph-tape-encoder-shortlist-buf-id tenc) 0))
                                 (begin
                                   (when (< lo (- nops 1))
                                     (graph-tape-submit-range! tenc lo (- nops 1) bn bp 0 akb))
                                   (let ((raw (exact-lmhead-pruner-submit! p bn 0.0 0)))
                                     (set-box! prn-ran? #t)
                                     (make-wave-ticket bid raw epoch)))
                                 (let ((raw (graph-tape-submit-range! tenc lo hi bn bp lm akb)))
                                   (set-box! prn-ran? #f)
                                   (make-wave-ticket bid raw epoch)))))
        .poll-ticket:      (lambda (tk expected-epoch)
                             (let ((v (ticket-matches-actuator? tk bid expected-epoch)))
                               (if (= v +ticket-completed+)
                                 (gpu-prog-poll-ticket prog (wave-ticket-slot-id tk))
                                 v)))
        .wait-ticket!:     (lambda (tk expected-epoch)
                             (let ((v (ticket-matches-actuator? tk bid expected-epoch)))
                               (if (= v +ticket-completed+)
                                 (gpu-prog-wait-ticket! prog (wave-ticket-slot-id tk))
                                 v)))
        .release-tickets!: (lambda () (gpu-prog-release-tickets! prog))
        .end-wave!:        (lambda (bn lm adv out-preds meta4)
                             (let ((rc (gpu-prog-end-wave! prog bn lm adv out-preds meta4)))
                               (when (unbox prn-ran?)
                                 (set-box! prn-ran? #f)
                                 (let ((p (unbox prn-box)))
                                   (when p
                                     (%check-pruner-health! p prn-on? prn-streak)
                                     (when (and (= rc 0) (> bn 0))
                                       (exact-lmhead-pruner-update-seeds! p (%s32->list out-preds bn))))))
                               rc))
        .compact-kv-plan!: (lambda (plan-u8) (gpu-prog-compact-kv-plan! prog plan-u8))
        .recur-snapshot!:  (lambda () (gpu-prog-recur-snapshot! prog))
        .recur-restore!:   (lambda () (gpu-prog-recur-restore! prog))
        .recur-replay!:    (lambda (na . rest)
                             (if (pair? rest)
                               (gpu-prog-recur-replay! prog na (car rest) (and (pair? (cdr rest)) (cadr rest)))
                               (gpu-prog-recur-replay! prog na)))
        .recur-restore-and-replay!: (lambda (na) (gpu-prog-recur-restore-and-replay! prog na))
        .step!:            (lambda (tok temp seed meta4)
                             (let* ((prn (and (unbox prn-on?) (unbox prn-seeded?) (unbox prn-box)
                                              (< (graph-tape-encoder-shortlist-buf-id tenc) 0)
                                              (unbox prn-box)))
                                    (rc  (gpu-prog-run-step! prog tenc tok temp seed meta4 prn step-tok1 step-out1 step-st4)))
                               (when (and prn (= rc 0))
                                 (%check-pruner-health! prn prn-on? prn-streak))
                               (let ((p (and (unbox prn-on?) (unbox prn-box))))
                                 (when (and p (= rc 0))
                                   (exact-lmhead-pruner-update-seeds! p (list tok (u32vector-ref meta4 0)))
                                   (set-box! prn-seeded? #t)))
                               rc))))))

;; Allocates ONE shared GPU shortlist buffer for `prog` and returns a toggle
;; closure `(enable? [extra-toks])` for draft-only 8K shortlist.
(def (make-metal-draft-shortlist-toggle prog actuator ranked-core-u32 (cap 8192))
  (let* ((vocab  (gpu-prog-vocab-size prog))
         (mseq   (gpu-prog-max-seq prog))
         (sl-cap (min vocab (max 64 cap)))
         (sl-buf (gpu-prog-alloc-raw-buf! prog (* sl-cap 4) 0))
         (sl-st  (make-emmu-kv-shortlist vocab mseq sl-cap))
         (sl-len (box 0)))
    (emmu-shortlist-set-static-core! sl-st ranked-core-u32)
    (let ((n (emmu-shortlist-compose! sl-st '() '())))
      (when (and (>= sl-buf 0) (> n 0))
        (gpu-prog-write-u32! prog sl-buf 0 (emmu-kv-shortlist-state-packed-ids sl-st) n)
        (set-box! sl-len n)))
    (lambda (enable? . rest)
      (if (and enable? (>= sl-buf 0))
        (begin
          (when (and (pair? rest) (pair? (car rest)))
            (let ((n (emmu-shortlist-compose! sl-st (car rest) '())))
              (when (> n 0)
                (gpu-prog-write-u32! prog sl-buf 0 (emmu-kv-shortlist-state-packed-ids sl-st) n)
                (set-box! sl-len n))))
          (when (> (unbox sl-len) 0)
            (.call actuator .set-shortlist! sl-buf (unbox sl-len))))
        (.call actuator .clear-shortlist!)))))

;; Proactive compile-only dyadic PSO & parametric tape prewarm.
;; Executes ZERO GPU compute waves while warming all canonical dyadic templates
;; (prefill B in {1,2,4,8,16,32,64}, decode B=1, linear/tree spec B in {2..32})
;; plus recurrent replay PSOs once per policy revision.
(def (gpu-prog-prewarm-dyadic-waves! prog tenc (coord-opt #f))
  (let ((work
         (lambda ()
           (let ((nops (gpu-prog-op-count prog)))
             (if (or (fx<= nops 0) (not (gpu-program-dev prog)))
               '(0 . 0)
               (let* ((_rb      (gpu-prog-runtime-bufs prog))
                      (need-mt  (* 64 8 8192 4))
                      (_mt      (when (< (gpu-program-moe-tmp-bytes prog) need-mt)
                                  (let ((nb (gpu-prog-alloc-raw-buf! prog need-mt 1)))
                                    (set! (gpu-program-moe-tmp-buf prog) nb)
                                    (set! (gpu-program-moe-tmp-bytes prog) need-mt))))
                      (has-rec? (and (gpu-prog-has-recurrent? prog) #t))
                      (has-ple? (and (gpu-prog-has-ple? prog) #t))
                      (old-save (gpu-program-wave-save-recur-in? prog))
                      (old-ro   (gpu-program-wave-gdn-readonly? prog))
                      (tcount   0)
                      (rcount   0)
                      (warm!    (lambda (B run-lm? save? ro-mode)
                                  (set! (gpu-program-wave-save-recur-in? prog) save?)
                                  (set! (gpu-program-wave-gdn-readonly? prog) ro-mode)
                                  (graph-tape-compile-or-patch-range! tenc 0 nops B 0 run-lm? 0)
                                  (set! tcount (fx+ tcount 1)))))
                 (dynamic-wind
                   void
                   (lambda ()
                     ;; Prefill dyadic classes (`run-lm? = #f`)
                     (for-each (lambda (b) (warm! b #f #f 0)) '(1 2 4 8 16 32 64))
                     ;; Single-token decode (`run-lm? = #t`)
                     (warm! 1 #t #f 0)
                     ;; Linear speculative decode (`B in {2, 4, 8}`, read-only GDN when recurrent)
                     (for-each (lambda (b) (warm! b #t has-rec? (if has-rec? 1 0))) '(2 4 8))
                     ;; Wide linear speculative decode (`B in {16, 32}`)
                     (for-each (lambda (b) (warm! b #t has-rec? 0)) '(16 32))
                     ;; Branching Tree-WY speculative decode (`B in {2, 4, 8}`, ro-tree mode)
                     (when has-rec?
                       (for-each (lambda (b) (warm! b #t #t 2)) '(2 4 8))
                       (for-each
                         (lambda (fn)
                           (when (fx>= (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0) 0)
                             (set! rcount (fx+ rcount 1))))
                         (if has-ple?
                           '("mg_compact_rows_by_plan" "mg_ple_gate_and_conv_b"
                             "mg_gdn_conv1d_silu_b" "mg_gdn_l2norm_qk_b" "mg_gdn_recurrence_b")
                           '("mg_compact_rows_by_plan" "mg_gdn_conv1d_silu_b"
                             "mg_gdn_l2norm_qk_b" "mg_gdn_recurrence_b")))))
                   (lambda ()
                     (set! (gpu-program-wave-save-recur-in? prog) old-save)
                     (set! (gpu-program-wave-gdn-readonly? prog) old-ro)))
                 (cons tcount rcount)))))))
    (if (dyadic-prewarm-coordinator? coord-opt)
      (dyadic-prewarm-run! coord-opt work)
      (begin (work) 'prewarmed))))

(def (make-metal-continuation-forward-fn prog _has-rec?
                                         (scheduler-proto #f)
                                         (aux-thunk-box #f)
                                         (require-0ulp? #f)
                                         (profile UnifiedAmxProfile.))
  (make-continuation-forward-fn
    (make-metal-wave-actuator prog profile)
    scheduler-proto
    aux-thunk-box
    require-0ulp?
    profile))
