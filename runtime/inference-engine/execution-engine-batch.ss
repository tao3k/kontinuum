;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Batch & Decode Execution Contexts (`runtime/inference-engine/execution-engine-batch.ss`).
;;;
;;; Zero C/FFI imports, `final: #t` typed records. Layer-major SMP pooled
;;; execution lives cohesively in `batch-layer-major.ss`.

(import :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/tiled-online-attention
        :tao3k/kontinuum/runtime/inference-engine/batch-causal-prefill
        :tao3k/kontinuum/runtime/inference-engine/batch-layer-major
        (only-in :tao3k/kontinuum/runtime/edvm/manifold-state
                 seq-edvm-manifold edvm-seq-manifold-dred-epoch
                 edvm-seq-manifold-plasticity-epoch edvm-seq-manifold-retracted-clause-mask
                 edvm-seq-manifold-l0-tlb)
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 l0-morphism-tlb? l0-morphism-tlb-lookup-and-run)
        (only-in :tao3k/kontinuum/runtime/edvm/oestm-single-flight
                 make-epistemic-promise-key linear-dma-pool-create
                 make-single-flight-request single-flight-run-batch-srfi226!
                 single-flight-batch-receipt-agent-results
                 single-flight-batch-receipt-leader-waves
                 single-flight-batch-receipt-coalesced-followers))

(export (struct-out batch-row)
        (struct-out batch-context)
        (struct-out decode-context)
        batch-ctx-create
        batch-ctx-destroy!
        batch-ctx-tpb
        batch-reset!
        batch-push!
        batch-push-unmasked!
        batch-push-ex!
        batch-push-unmasked-ex!
        batch-push-probe-ex!
        batch-exec-rows-core!
        batch-exec!
        batch-result-token
        batch-result-entropy-mbits
        batch-lm-head-skips
        batch-causal-chunk-waves
        batch-spec-op-dispatches
        batch-looped-prelude-skips
        batch-l0-short-circuits
        batch-sf-leader-waves
        batch-sf-coalesced-followers
        batch-layer-major-waves
        batch-prewave-syncs
        batch-smp-parallel-waves
        batch-smp-pool-spawn-count
        batch-smp-pool-dispatch-count
        batch-smp-scratch-reuse-hits
        batch-set-smp-workers!
        batch-attach-layer-tape-sink!
        batch-layer-tape-receipts
        batch-set-layer-slice-plan!
        batch-ensure-spec-ssm-ring!
        batch-advise-spec-ssm-ring-idle!
        batch-set-spec-ssm-capture!
        hybrid-ssm-commit-spec-row!
        hybrid-ssm-commit-ring-slot!
        decode-ctx-create
        decode-ctx-destroy!
        model-decode-step!)

;; ── Batch & Decode Context Lifecycle ─────────────────────────────────────────

(def (batch-ctx-create model max-batch max-seq)
  (if (or (not (model-instance? model)) (<= max-batch 0) (<= max-seq 0))
    #f
    (let ((hrows (make-vector max-batch #f))
          (hdim  (max 1 (model-hidden-dim model))))
      (let lp ((i 0))
        (when (fx< i max-batch)
          (vector-set! hrows i (make-f32vector hdim 0.0))
          (lp (fx+ i 1))))
      (make-batch-context
        model max-batch max-seq (max 1 (model-tokens-per-block model))
        (make-vector max-batch #f) 0
        (make-s32vector max-batch 0)
        (make-vector max-batch #f)
        (make-u64vector max-batch 0)
        hrows
        (make-s32vector max-batch -1)
        0 0
        0 0
        0 0 0
        0 0
        0 0 #f 0 0
        #f
        #f '()
        0 (model-n-layers model) 0
        #f 0 #f))))

(def (batch-ctx-destroy! bc)
  (batch-smp-pool-destroy! bc)
  (when (batch-context? bc)
    (set! (batch-context-wave-scratch bc) #f))
  (void))

(def (batch-ctx-tpb bc) (if (batch-context? bc) (batch-context-tpb bc) 16))

(def (batch-reset! bc)
  (when (batch-context? bc)
    (set! (batch-context-count bc) 0)
    (let ((m (batch-context-model bc)))
      (set! (batch-context-slice-start bc) 0)
      (set! (batch-context-slice-end bc) (model-n-layers m))
      (set! (batch-context-slice-flags bc) 0)
      (set! (batch-context-tape-receipts bc) '())
      (let ((ts (batch-context-tape-sink bc)))
        (when (vector? ts) (vector-set! ts 2 0)))))
  (void))

(def (%push-row! bc seq pos tok mask want-logits (read-only? #f) (l0-key #f) (l0-fwht #f))
  (if (or (not (batch-context? bc))
          (fx>= (batch-context-count bc) (batch-context-max-batch bc)))
    -1
    (let ((idx (batch-context-count bc)))
      (vector-set! (batch-context-rows bc) idx
                   (make-batch-row seq pos tok mask want-logits read-only? l0-key l0-fwht))
      (set! (batch-context-count bc) (fx+ idx 1))
      idx)))

(def (batch-push! bc seq pos tok mask) (%push-row! bc seq pos tok mask 1))
(def (batch-push-unmasked! bc seq pos tok) (%push-row! bc seq pos tok #f 1))
(def (batch-push-ex! bc seq pos tok mask wl) (%push-row! bc seq pos tok mask wl))
(def (batch-push-unmasked-ex! bc seq pos tok wl) (%push-row! bc seq pos tok #f wl))
(def (batch-push-probe-ex! bc seq pos tok mask wl read-only? (l0-key #f) (l0-fwht #f))
  (%push-row! bc seq pos tok mask wl (and read-only? #t) l0-key l0-fwht))

(def (batch-result-token bc idx)
  (if (and (batch-context? bc) (fx>= idx 0) (fx< idx (batch-context-max-batch bc)))
    (s32vector-ref (batch-context-results bc) idx) -1))

(def (batch-result-entropy-mbits bc idx)
  (if (and (batch-context? bc) (fx>= idx 0) (fx< idx (batch-context-max-batch bc)))
    (s32vector-ref (batch-context-step-entropy-mbits bc) idx) -1))

(def (batch-lm-head-skips bc) (if (batch-context? bc) (batch-context-lm-head-skips bc) 0))
(def (batch-causal-chunk-waves bc) (if (batch-context? bc) (batch-context-causal-chunk-waves bc) 0))

(def (batch-spec-op-dispatches bc) (if (batch-context? bc) (batch-context-spec-op-dispatches bc) 0))
(def (batch-looped-prelude-skips bc) (if (batch-context? bc) (batch-context-looped-prelude-skips bc) 0))
(def (batch-l0-short-circuits bc) (if (batch-context? bc) (batch-context-l0-short-circuits bc) 0))
(def (batch-sf-leader-waves bc) (if (batch-context? bc) (batch-context-sf-leader-waves bc) 0))
(def (batch-sf-coalesced-followers bc) (if (batch-context? bc) (batch-context-sf-coalesced-followers bc) 0))
(def (batch-layer-major-waves bc) (if (batch-context? bc) (batch-context-layer-major-waves bc) 0))
(def (batch-prewave-syncs bc) (if (batch-context? bc) (batch-context-prewave-syncs bc) 0))
(def (batch-smp-parallel-waves bc) (if (batch-context? bc) (batch-context-smp-parallel-waves bc) 0))
(def (batch-smp-pool-spawn-count bc) (if (batch-context? bc) (batch-context-smp-total-spawns bc) 0))
(def (batch-smp-pool-dispatch-count bc) (if (batch-context? bc) (batch-context-smp-total-dispatches bc) 0))

(def (batch-set-smp-workers! bc n)
  (when (batch-context? bc)
    (let ((nw (fxmax 0 n)))
      (unless (fx= (batch-context-smp-workers bc) nw)
        (batch-smp-pool-destroy! bc)
        (set! (batch-context-smp-workers bc) nw))))
  (void))

(def (batch-layer-tape-receipts bc) (if (batch-context? bc) (reverse (batch-context-tape-receipts bc)) '()))

(def (batch-attach-layer-tape-sink! bc backend tape max-records pso-main pso-eora
                                    buf-weights-fn buf-x buf-out buf-eora-u-fn buf-eora-v-fn)
  (when (batch-context? bc)
    (set! (batch-context-tape-receipts bc) '())
    (set! (batch-context-tape-sink bc)
          (if (and backend (u8vector? tape))
            (vector backend tape 0 max-records pso-main pso-eora
                    buf-weights-fn buf-x buf-out buf-eora-u-fn buf-eora-v-fn)
            #f)))
  (void))

(def (batch-set-layer-slice-plan! bc start-l end-l flags)
  (when (batch-context? bc)
    (let ((nl (model-n-layers (batch-context-model bc))))
      (set! (batch-context-slice-start bc) (max 0 (min nl start-l)))
      (set! (batch-context-slice-end bc)   (max 0 (min nl (if (fx= end-l 0) nl end-l))))
      (set! (batch-context-slice-flags bc) flags)))
  (void))

(def (batch-ensure-spec-ssm-ring! bc model rows)
  (if (or (not (batch-context? bc)) (<= rows 0))
    0
    (begin
      (when (or (not (batch-context-ssm-ring bc))
                (< (batch-context-ssm-ring-cap bc) rows))
        (set! (batch-context-ssm-ring bc) (make-vector rows #f))
        (set! (batch-context-ssm-ring-cap bc) rows))
      1)))

(def (batch-advise-spec-ssm-ring-idle! bc model keep-rows)
  (if (not (batch-context? bc))
    0
    (let* ((cap (batch-context-ssm-ring-cap bc))
           (drop (max 0 (- cap keep-rows)))
           (sb (max 64 (model-ssm-snapshot-bytes model))))
      (when (and (> drop 0) (batch-context-ssm-ring bc))
        (let ((r (batch-context-ssm-ring bc)))
          (let lp ((i keep-rows))
            (when (fx< i cap) (vector-set! r i #f) (lp (fx+ i 1))))))
      (* drop sb))))

(def (batch-set-spec-ssm-capture! bc enable)
  (when (batch-context? bc)
    (set! (batch-context-ssm-capture? bc) (not (fx= enable 0))))
  (void))

(def (hybrid-ssm-commit-spec-row! model seq blk-idx bc row-idx)
  (if (and (batch-context? bc) (batch-context-ssm-ring bc)
           (fx>= row-idx 0) (fx< row-idx (batch-context-ssm-ring-cap bc)))
    (commit-ssm-state-to-seq! model seq blk-idx (vector-ref (batch-context-ssm-ring bc) row-idx))
    1))

(def (hybrid-ssm-commit-ring-slot! model seq win-blk bc ring-slot _fast _pos)
  (hybrid-ssm-commit-spec-row! model seq win-blk bc ring-slot))

(def (decode-ctx-create model max-seq-len) (and (model-instance? model) (make-decode-context model max-seq-len)))
(def (decode-ctx-destroy! _ctx) (void))

(def (model-decode-step! model _dctx seq pos tok allowed-mask-lo)
  (if (not (model-instance? model)) -1
    (let-values (((nt _logits _fnv)
                  (forward-row-step! model seq pos tok allowed-mask-lo #f 0 (model-n-layers model) #f)))
      nt)))

;; ── Core Row-Stepping Forward Driver (L0 Short-Circuit + Single-Flight) ──────

(def (%row-unmasked? mask) (or (not mask) (and (integer? mask) (<= mask 0))))

(def (%row-manifold-epochs seq)
  (let ((mf (seq-edvm-manifold seq)))
    (if mf
      (values (edvm-seq-manifold-plasticity-epoch mf) (edvm-seq-manifold-dred-epoch mf)
              (edvm-seq-manifold-retracted-clause-mask mf) (edvm-seq-manifold-l0-tlb mf))
      (values 0 0 0 #f))))

(def (%rows-side-effect-safe-coalescable? r1 wl1 pep1 dep1 ret1 r2 wl2 pep2 dep2 ret2)
  (and (fx= (batch-row-pos r1) (batch-row-pos r2)) (fx= (batch-row-tok r1) (batch-row-tok r2))
       (equal? (batch-row-mask r1) (batch-row-mask r2)) (eq? wl1 wl2)
       (fx= pep1 pep2) (fx= dep1 dep2) (= ret1 ret2)
       (or (eq? (batch-row-seq r1) (batch-row-seq r2))
           (and (batch-row-read-only? r1) (batch-row-read-only? r2)))))

(def (batch-exec-rows-core! model bc compute-logits on-row-logits)
  (let* ((n       (batch-context-count bc))
         (rows    (batch-context-rows bc))
         (res     (batch-context-results bc))
         (lrows   (batch-context-logits-rows bc))
         (lfnv    (batch-context-logits-fnv64 bc))
         (sl-s    (batch-context-slice-start bc))
         (sl-e    (batch-context-slice-end bc))
         (nl-phys (model-n-layers model))
         (full-l? (and (fx= sl-s 0) (fx>= sl-e nl-phys)))
         (cap?    (and (batch-context-ssm-capture? bc) (batch-context-ssm-ring bc)))
         (nl      (model-logical-cache-slots model))
         (row-pep (make-vector n 0))
         (row-dep (make-vector n 0))
         (row-ret (make-vector n 0))
         (row-ev? (make-vector n #f))
         (row-wl? (make-vector n #f))
         (ent-v   (batch-context-step-entropy-mbits bc))
         (vsz     (model-vocab-size model))
         (done?   (make-vector n #f))
         (l0-hits 0)
         (pending-idxs '()))
    ;; Epoch- & retraction-fenced `L0` Epistemic Morphism TLB Short-Circuit (`0` GPU wakes).
    (let lp ((i 0))
      (when (fx< i n)
        (let* ((r   (vector-ref rows i))
               (ev? (batch-row-needs-lm-eval? compute-logits (batch-row-want-logits r)))
               (wl? (batch-row-needs-dense-logits? compute-logits (batch-row-want-logits r))))
          (vector-set! row-ev? i ev?)
          (vector-set! row-wl? i wl?)
          (when (and (s32vector? ent-v) (fx< i (s32vector-length ent-v)))
            (s32vector-set! ent-v i -1))
          (let-values (((pep dep ret tlb) (%row-manifold-epochs (batch-row-seq r))))
            (vector-set! row-pep i pep)
            (vector-set! row-dep i dep)
            (vector-set! row-ret i ret)
            (if (and full-l? (not wl?) (%row-unmasked? (batch-row-mask r))
                     (not cap?) (l0-morphism-tlb? tlb)
                     (symbol? (batch-row-l0-key r)) (vector? (batch-row-l0-fwht-lanes r)))
              (let-values (((hit? val _wakes)
                            (l0-morphism-tlb-lookup-and-run
                              tlb (batch-row-l0-key r) (batch-row-l0-fwht-lanes r)
                              pep dep (list (batch-row-pos r) (batch-row-tok r) ret))))
                (if (and hit? (fixnum? val))
                  (begin
                    (s32vector-set! res i val)
                    (vector-set! lrows i #f)
                    (u64vector-set! lfnv i 0)
                    (vector-set! done? i #t)
                    (set! l0-hits (fx+ l0-hits 1)))
                  (set! pending-idxs (cons i pending-idxs))))
              (set! pending-idxs (cons i pending-idxs)))))
        (lp (fx+ i 1))))
    (when (fx> l0-hits 0)
      (set! (batch-context-l0-short-circuits bc)
        (fx+ (batch-context-l0-short-circuits bc) l0-hits)))
    ;; Side-effect-sound `SRFI-226` Single-Flight Coalescing (`K -> 1` leader wave).
    (let* ((pend (reverse pending-idxs))
           (m    (length pend)))
      (when (fx> m 0)
        (let* ((gid-vec (make-vector n -1))
               (leaders '())
               (next-g  0)
               (has-dup? #f))
          (for-each
            (lambda (i)
              (let ((ri (vector-ref rows i)))
                (let flp ((ls leaders))
                  (if (null? ls)
                    (begin
                      (vector-set! gid-vec i next-g)
                      (set! leaders (cons (cons i next-g) leaders))
                      (set! next-g (fx+ next-g 1)))
                    (let* ((li (caar ls))
                           (lg (cdar ls)))
                      (if (and (not cap?)
                               (%rows-side-effect-safe-coalescable?
                                 (vector-ref rows li) (vector-ref row-wl? li)
                                 (vector-ref row-pep li) (vector-ref row-dep li) (vector-ref row-ret li)
                                 ri (vector-ref row-wl? i)
                                 (vector-ref row-pep i) (vector-ref row-dep i) (vector-ref row-ret i)))
                        (begin (vector-set! gid-vec i lg) (set! has-dup? #t))
                        (flp (cdr ls))))))))
            pend)
          (if (not has-dup?)
            (let-values (((causal-ok? same-seq?) (batch-rows-causal-chunk-admissible? rows pend)))
              (if (and (fx>= m 1) (not cap?) (fx> sl-e sl-s)
                       (not (and (model-prop model 'loop-adapter #f) (> (model-loop-passes model) 1)))
                       causal-ok?)
                (begin
                  (when (fx= m 1)
                    (record-smp-m1-wave!))
                  (when same-seq?
                    (set! (batch-context-causal-chunk-waves bc)
                      (fx+ (batch-context-causal-chunk-waves bc) 1)))
                  (exec-layer-major-batch!
                    model bc rows pend m row-wl? sl-s sl-e nl-phys res lrows lfnv on-row-logits
                    row-ev? same-seq?))
                (for-each
                  (lambda (i)
                    (let* ((r    (vector-ref rows i))
                           (cvec (and cap? (< i (batch-context-ssm-ring-cap bc))
                                      (let ((v (make-vector (max 1 nl) #f)))
                                        (vector-set! (batch-context-ssm-ring bc) i v)
                                        v)))
                           (ev?  (vector-ref row-ev? i))
                           (wl?  (vector-ref row-wl? i))
                           (hbuf (vector-ref (batch-context-hidden-rows bc) i)))
                      (unless ev?
                        (set! (batch-context-lm-head-skips bc)
                          (fx+ (batch-context-lm-head-skips bc) 1)))
                      (let-values (((nt logits fnv)
                                    (forward-row-step/eval!
                                      model (batch-row-seq r) (batch-row-pos r)
                                      (batch-row-tok r) (batch-row-mask r)
                                      wl? sl-s sl-e cvec hbuf #f ev?)))
                        (when (fx>= sl-e nl-phys)
                          (s32vector-set! res i nt)
                          (vector-set! lrows i logits)
                          (u64vector-set! lfnv i fnv)
                          (when (and ev? (f32vector? logits) (s32vector? ent-v) (fx< i (s32vector-length ent-v)))
                            (let-values (((_t em) (batch-logits-argmax-and-entropy-mbits logits vsz (batch-row-mask r))))
                              (s32vector-set! ent-v i em)))
                          (when (and ev? (procedure? on-row-logits))
                            (on-row-logits i logits fnv))))))
                  pend)))
            (let* ((pool (linear-dma-pool-create (fxmax 1 next-g)))
                   (wbytes (fxmax 64 (model-kv-block-bytes model)))
                   (reqs
                     (map (lambda (i)
                            (let* ((r   (vector-ref rows i))
                                   (gid (vector-ref gid-vec i))
                                   (key (make-epistemic-promise-key
                                          gid (vector-ref row-pep i) (vector-ref row-dep i)
                                          (fx+ (fx* (batch-row-pos r) 131) (batch-row-tok r))))
                                   (wl? (vector-ref row-wl? i))
                                   (hbuf (vector-ref (batch-context-hidden-rows bc) i)))
                              (make-single-flight-request
                                (string->symbol (string-append "row-" (number->string i)))
                                key wbytes
                                (lambda ()
                                  (let-values (((nt logits fnv)
                                                (forward-row-step! model (batch-row-seq r) (batch-row-pos r)
                                                                   (batch-row-tok r) (batch-row-mask r)
                                                                   wl? sl-s sl-e #f hbuf)))
                                    (vector nt logits fnv hbuf))))))
                          pend))
                   (rcpt (single-flight-run-batch-srfi226! pool reqs))
                   (rlist (single-flight-batch-receipt-agent-results rcpt)))
              (set! (batch-context-sf-leader-waves bc)
                (fx+ (batch-context-sf-leader-waves bc)
                     (single-flight-batch-receipt-leader-waves rcpt)))
              (set! (batch-context-sf-coalesced-followers bc)
                (fx+ (batch-context-sf-coalesced-followers bc)
                     (single-flight-batch-receipt-coalesced-followers rcpt)))
              (for-each
                (lambda (i)
                  (let* ((sym  (string->symbol (string-append "row-" (number->string i))))
                         (cell (assq sym rlist))
                         (vec  (and cell (cdr cell))))
                    (when (vector? vec)
                      (let ((nt     (vector-ref vec 0))
                            (logits (vector-ref vec 1))
                            (fnv    (vector-ref vec 2))
                            (src-h  (vector-ref vec 3))
                            (dst-h  (vector-ref (batch-context-hidden-rows bc) i)))
                        (when (and (fx< sl-e nl-phys) (f32vector? src-h) (f32vector? dst-h)
                                   (not (eq? src-h dst-h)))
                          (let ((hlen (fxmin (f32vector-length src-h) (f32vector-length dst-h))))
                            (let hlp ((k 0))
                              (when (fx< k hlen)
                                (f32vector-set! dst-h k (f32vector-ref src-h k))
                                (hlp (fx+ k 1))))))
                        (when (fx>= sl-e nl-phys)
                          (s32vector-set! res i nt)
                          (vector-set! lrows i logits)
                          (u64vector-set! lfnv i fnv)
                          (when (procedure? on-row-logits)
                            (on-row-logits i logits fnv)))))))
                pend))))))
    (set! (batch-context-spec-op-dispatches bc)
      (+ (batch-context-spec-op-dispatches bc) (* n (max 1 (- sl-e sl-s)))))
    (when (and (> (model-loop-passes model) 1) (> (model-loop-core-start model) 0) (> n 1))
      (set! (batch-context-looped-prelude-skips bc)
        (+ (batch-context-looped-prelude-skips bc) (- n 1))))
    n))

(def (batch-exec! model bc _det)
  (if (or (not (model-instance? model)) (not (batch-context? bc)))
    -1
    (batch-exec-rows-core! model bc 1 #f)))
