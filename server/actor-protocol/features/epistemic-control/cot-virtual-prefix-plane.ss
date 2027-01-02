;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/cot-virtual-prefix-plane
;;; Module:    Server.EpistemicPlane
;;;
;;; Zero-Extra-Wave Logprob-Derived Step-Entropy Extractor (`VPA-3`) &
;;; Virtual-to-Physical CoT Prefix Alignment Telemetry Surface (`VPA-1`/`VPA-2`):
;;;   - Extracts integer milli-bit Shannon entropy (`0..16000` mbits) directly
;;;     from already-materialized host `lp-entry` (`top_logprobs` / `logprob`)
;;;     with `0` extra GPU waves, `0` host syncs, and `0` C/FFI calls.
;;;   - Exposes lock-free atomic telemetry for `/metrics` and PBTs.

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/inference-engine/ssm-cot-clean-checkpoint
        :tao3k/kontinuum/server/wire/spec-prefix-admission)

(export
  logprob-entry->step-entropy-mbits
  attach-req-ssm-pre-think-snapshot!
  consume-req-ssm-pre-think-snapshot!
  record-ssm-cot-clean-replay!
  cot-vpa-plane-metrics-hash
  reset-cot-vpa-plane-metrics!)

(declare (block) (standard-bindings) (extended-bindings))

(def +ln2+ 0.6931471805599453)
(def *cot-vpa-logprob-entropy-samples* (make-atomic-fxbox 0))
(def *cot-vpa-low-entropy-samples*     (make-atomic-fxbox 0))
(def *cot-vpa-ssm-snapshots-captured*  (make-atomic-fxbox 0))
(def *cot-vpa-ssm-clean-replays*       (make-atomic-fxbox 0))
(def *cot-vpa-ssm-body-toks-replayed*  (make-atomic-fxbox 0))
(def %req-ssm-pre-think-snap-box       (make-atomic-box '()))

(def (attach-req-ssm-pre-think-snapshot! (req-id : :string) (snap : ssm-cot-pre-think-snapshot)) => :void
  (let cas-lp ()
    (let* ((cur (atomic-box-ref %req-ssm-pre-think-snap-box (memory-order acquire)))
           (flt (let lp ((xs cur) (acc '()))
                  (cond ((null? xs) (reverse acc))
                        ((string=? (:- (caar xs) :string) req-id) (lp (cdr xs) acc))
                        (else (lp (cdr xs) (cons (car xs) acc))))))
           (nxt (cons (cons req-id snap) flt)))
      (unless (eq? (atomic-box-compare-and-swap!
                     %req-ssm-pre-think-snap-box cur nxt (memory-order acquire-release))
                   cur)
        (cas-lp))))
  (atomic-fxbox-fetch-add! *cot-vpa-ssm-snapshots-captured* 1 (memory-order relaxed))
  (void))

(def (consume-req-ssm-pre-think-snapshot! (req-id : :string))
  (let ((found #f))
    (let cas-lp ()
      (let* ((cur (atomic-box-ref %req-ssm-pre-think-snap-box (memory-order acquire)))
             (hit #f)
             (flt (let lp ((xs cur) (acc '()))
                    (cond ((null? xs) (reverse acc))
                          ((string=? (:- (caar xs) :string) req-id)
                           (set! hit (cdar xs))
                           (lp (cdr xs) acc))
                          (else (lp (cdr xs) (cons (car xs) acc)))))))
        (if (not hit)
          (set! found #f)
          (if (eq? (atomic-box-compare-and-swap!
                     %req-ssm-pre-think-snap-box cur flt (memory-order acquire-release))
                   cur)
            (set! found hit)
            (cas-lp)))))
    found))

(def (record-ssm-cot-clean-replay! (replayed-body-toks : :fixnum)) => :void
  (atomic-fxbox-fetch-add! *cot-vpa-ssm-clean-replays* 1 (memory-order relaxed))
  (when (fx> replayed-body-toks 0)
    (atomic-fxbox-fetch-add! *cot-vpa-ssm-body-toks-replayed* replayed-body-toks (memory-order relaxed)))
  (void))

(def (%clamp-mbits (x : :flonum)) => :fixnum
  (let ((n (:- (inexact->exact (round x)) :fixnum)))
    (cond ((fx< n 0) 0)
          ((fx> n 16000) 16000)
          (else n))))

;; Computes exact integer milli-bit step entropy from an OpenAI `lp-entry`
;; hash (`{"logprob": <fl>, "top_logprobs": [{"logprob": <fl>}, ...]}`).
;; Returns `-1` when `lp-entry` is absent (`0` overhead on greedy fast-path).
(def (logprob-entry->step-entropy-mbits lp-entry) => :fixnum
  (if (not (hash-table? lp-entry))
    -1
    (let* ((tops (hash-get lp-entry "top_logprobs"))
           (chosen-lp (hash-get lp-entry "logprob"))
           (mbits
            (cond
              ((pair? tops)
               (let lp ((xs tops) (h-nats 0.0) (seen? #f))
                 (if (null? xs)
                   (if seen? (%clamp-mbits (* 1000.0 (/ h-nats +ln2+))) -1)
                   (let* ((item (car xs))
                          (tlp (and (hash-table? item) (hash-get item "logprob"))))
                     (if (and (real? tlp) (<= tlp 0.0))
                       (let* ((lpf (exact->inexact tlp))
                              (p   (exp lpf))
                              (term (if (> p 0.0) (* (- p) lpf) 0.0)))
                         (lp (cdr xs) (+ h-nats term) #t))
                       (lp (cdr xs) h-nats seen?))))))
              ((and (real? chosen-lp) (<= chosen-lp 0.0))
               (%clamp-mbits (* 1000.0 (/ (- (exact->inexact chosen-lp)) +ln2+))))
              (else -1))))
      (let ((res (:- mbits :fixnum)))
        (when (fx>= res 0)
          (atomic-fxbox-fetch-add! *cot-vpa-logprob-entropy-samples* 1 (memory-order relaxed))
          (when (fx<= res 850)
            (atomic-fxbox-fetch-add! *cot-vpa-low-entropy-samples* 1 (memory-order relaxed))))
        res))))

(def (cot-vpa-plane-metrics-hash)
  (hash ("authority" "server/actor-protocol/features/epistemic-control/cot-virtual-prefix-plane")
        ("virtual_prefix_hits" (spec-vpa-virtual-prefix-hits))
        ("virtual_prefix_body_toks_saved" (spec-vpa-body-toks-saved))
        ("virtual_prefix_skipped_think_toks" (spec-vpa-skipped-think-toks))
        ("virtual_prefix_bpe_resync_hits" (spec-vpa-bpe-resync-hits))
        ("disk_cot_spans_restored" (spec-vpa-disk-spans-restored))
        ("ssm_pre_think_snapshots_captured"
         (atomic-fxbox-ref *cot-vpa-ssm-snapshots-captured* (memory-order acquire)))
        ("ssm_cot_clean_replays"
         (atomic-fxbox-ref *cot-vpa-ssm-clean-replays* (memory-order acquire)))
        ("ssm_cot_body_toks_replayed"
         (atomic-fxbox-ref *cot-vpa-ssm-body-toks-replayed* (memory-order acquire)))
        ("logprob_entropy_samples"
         (atomic-fxbox-ref *cot-vpa-logprob-entropy-samples* (memory-order acquire)))
        ("logprob_low_entropy_samples"
         (atomic-fxbox-ref *cot-vpa-low-entropy-samples* (memory-order acquire)))))

(def (reset-cot-vpa-plane-metrics!) => :void
  (spec-vpa-reset-metrics!)
  (atomic-fxbox-set! *cot-vpa-logprob-entropy-samples* 0 (memory-order release))
  (atomic-fxbox-set! *cot-vpa-low-entropy-samples* 0 (memory-order release))
  (atomic-fxbox-set! *cot-vpa-ssm-snapshots-captured* 0 (memory-order release))
  (atomic-fxbox-set! *cot-vpa-ssm-clean-replays* 0 (memory-order release))
  (atomic-fxbox-set! *cot-vpa-ssm-body-toks-replayed* 0 (memory-order release))
  (atomic-box-set! %req-ssm-pre-think-snap-box '() (memory-order release))
  (void))
