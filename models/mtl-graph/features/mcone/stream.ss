;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/stream
;;; Feature:   Mcone (`Models.MtlGraph` Yuanxu Feature)
;;;
;;; Zero-restore contiguous multi-turn M-Cone streaming session controller.
;;; Carries forward `(warm-frontier, rolling-history, persistent mcone-draft-state,
;;; mcone-calibrator-state, chained Lean 4 digest)` across turns so consecutive
;;; streaming turns run with `init-slot-id = -1` (`0` entry restore blits,
;;; `0` cross-turn seed waves, compounding hierarchical draft accuracy, and
;;; unbroken cryptographic proof-chain continuity).

(import (only-in :clan/poo/object .@ .cc object?)
        :tao3k/kontinuum/runtime/wavefront/device-program
        "../../func.ss"
        "../../session-lineage.ss"
        "./types.ss"
        "./draft.ss"
        "./calibrator.ss"
        "./neural-spine.ss"
        "./objects.ss")

(export
  (struct-out mcone-stream-state)
  new-mcone-stream-state
  mcone-stream-attach-neural-spine!
  mcone-stream-reset!
  mcone-stream-contiguous?
  mcone-stream-run-turn!
  mcone-stream-stats)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct mcone-stream-state
  ((draft-state           : :t)
   (calibrator            : :t)
   (rolling-history       : :list)
   (last-frontier         : :t)
   (stream-pos            : :fixnum)
   (last-next-token       : :fixnum)
   (last-digest           : :string)
   (turns-executed        : :fixnum)
   (contiguous-turns      : :fixnum)
   (total-committed       : :fixnum)
   (total-spec-hits       : :fixnum)
   (total-spec-misses     : :fixnum)
   (entry-restore-blits   : :fixnum)
   (cross-turn-seed-waves : :fixnum)
   (neural-spine          : :t)
   (policy                : :t))
  final: #t)

(def (new-mcone-stream-state
       policy: (policy :~ object? := MconeStreamPolicy.)
       seed-tokens: (seed-toks : :list := '())
       neural-spine: (nspine #f))
  => mcone-stream-state
  (let* ((dpol (if (object? (.@ policy draft-policy)) (.@ policy draft-policy) MconeDraftPredictorPolicy.))
         (cpol (if (object? (.@ policy calibrator-policy)) (.@ policy calibrator-policy) MconeCalibratorPolicy.))
         (d    (new-mcone-draft-state))
         (cal  (new-mcone-calibrator-state policy: cpol))
         (hw   (fxmax 8 (as-fixnum-or (.@ policy history-window) 64)))
         (gdig (let ((s (.@ policy genesis-digest)))
                 (if (and (string? s) (fx> (string-length s) 0)) s "mcone-spec-multi-root-genesis-v1"))))
    (when (pair? seed-toks)
      (mcone-draft-seed-tokens! d seed-toks policy: dpol))
    (make-mcone-stream-state
      d cal (tail-up-to seed-toks hw) #f -1 -1 gdig 0 0 0 0 0 0 0 nspine policy)))

(def (mcone-stream-attach-neural-spine! (st : mcone-stream-state) nspine)
  (set! (mcone-stream-state-neural-spine st) nspine)
  st)

(def (mcone-stream-reset! (st : mcone-stream-state) seed-tokens: (seed-toks : :list := '()))
  (let* ((pol  (mcone-stream-state-policy st))
         (dpol (if (object? (.@ pol draft-policy)) (.@ pol draft-policy) MconeDraftPredictorPolicy.))
         (cpol (if (object? (.@ pol calibrator-policy)) (.@ pol calibrator-policy) MconeCalibratorPolicy.))
         (hw   (fxmax 8 (as-fixnum-or (.@ pol history-window) 64)))
         (d    (new-mcone-draft-state))
         (gdig (let ((s (.@ pol genesis-digest)))
                 (if (and (string? s) (fx> (string-length s) 0)) s "mcone-spec-multi-root-genesis-v1"))))
    (when (pair? seed-toks)
      (mcone-draft-seed-tokens! d seed-toks policy: dpol))
    (set! (mcone-stream-state-draft-state st) d)
    (set! (mcone-stream-state-calibrator st) (new-mcone-calibrator-state policy: cpol))
    (set! (mcone-stream-state-rolling-history st) (tail-up-to seed-toks hw))
    (set! (mcone-stream-state-last-frontier st) #f)
    (set! (mcone-stream-state-stream-pos st) -1)
    (set! (mcone-stream-state-last-next-token st) -1)
    (set! (mcone-stream-state-last-digest st) gdig)
    (set! (mcone-stream-state-turns-executed st) 0)
    (set! (mcone-stream-state-contiguous-turns st) 0)
    (set! (mcone-stream-state-total-committed st) 0)
    (set! (mcone-stream-state-total-spec-hits st) 0)
    (set! (mcone-stream-state-total-spec-misses st) 0)
    (set! (mcone-stream-state-entry-restore-blits st) 0)
    (set! (mcone-stream-state-cross-turn-seed-waves st) 0)
    st))

;; Pure lockstep check: true iff `sess` is at the exact `(pos, next-tok)` left
;; by the previous streaming turn and a matching warm frontier is cached.
(def (mcone-stream-contiguous? (st : mcone-stream-state) sess) => :boolean
  (and (mtl-graph-session-vector? sess)
       (fx>= (mcone-stream-state-stream-pos st) 0)
       (let ((g   (vector-ref sess 2))
             (lf  (mcone-stream-state-last-frontier st))
             (nt  (vector-ref sess 7)))
         (and (fx= (gpu-prog-pos g) (mcone-stream-state-stream-pos st))
              (fx= nt (mcone-stream-state-last-next-token st))
              (list? lf) (fx= (length lf) 3)
              (pair? (car lf)) (fx= (caar lf) nt)))))

;; Execute one multi-round M-Cone turn on `sess` with persistent draft memory,
;; self-calibrating EWMA policy refinement, and zero-restore contiguous entry
;; (`init-slot-id = -1`) whenever `mcone-stream-contiguous?` holds.
;; Returns `(values outcome contiguous? entry-blits-this-turn)`.
(def (mcone-stream-run-turn!
       (st : mcone-stream-state) sess
       fallback-slot-id: (fallback-slot : :fixnum := 0)
       unified-floor: (unified-floor : :fixnum := 0)
       policy: (override-pol #f)
       seed-tokens: (extra-seeds : :list := '())
       exclude-toks: (excl : :list := '())
       initial-frontier: (override-front #f)
       use-calibrator?: (use-cal? : :boolean := #t)
       basin-trigger-fn: (basin-fn #f))
  (let* ((base-pol (if (object? override-pol) override-pol (mcone-stream-state-policy st)))
         (dpol     (if (object? (.@ base-pol draft-policy)) (.@ base-pol draft-policy) MconeDraftPredictorPolicy.))
         (hw       (fxmax 8 (as-fixnum-or (.@ (mcone-stream-state-policy st) history-window) 64)))
         (d        (mcone-stream-state-draft-state st))
         (cal      (and use-cal? (mcone-stream-state-calibrator st)))
         (contig?  (mcone-stream-contiguous? st sess))
         (slot-arg (if contig? -1 fallback-slot))
         (eblit    (if (fx>= slot-arg 0) 1 0))
         (init-fr  (cond
                    ((and (list? override-front) (fx= (length override-front) 3)) override-front)
                    (contig? (mcone-stream-state-last-frontier st))
                    (else #f)))
         (turn-pol (if (and contig? (fx> (string-length (mcone-stream-state-last-digest st)) 0))
                     (.cc base-pol genesis-digest: (mcone-stream-state-last-digest st))
                     base-pol))
         (fout     (box #f)))
    (when (pair? extra-seeds)
      (mcone-draft-seed-tokens! d extra-seeds policy: dpol)
      (set! (mcone-stream-state-rolling-history st)
            (tail-up-to (append (mcone-stream-state-rolling-history st) extra-seeds) hw)))
    (let* ((nsh (mcone-stream-state-neural-spine st))
           (sfn (and (mcone-neural-spine-handle? nsh)
                     (mcone-neural-spine-propose-fn nsh calibrator: cal policy: turn-pol)))
           (cfn (and (mcone-neural-spine-handle? nsh)
                     (mcone-neural-spine-commit-fn nsh)))
           (yfn (and (mcone-neural-spine-handle? nsh)
                     (mcone-neural-spine-sync-fn nsh)))
           (out (mcone-run-speculative-multi-root-search!
                  sess slot-arg unified-floor
                  policy: turn-pol exclude-toks: excl
                  seed-tokens: (tail-up-to (mcone-stream-state-rolling-history st) 2)
                  initial-frontier: init-fr
                  draft-cache: d calibrator: cal frontier-out: fout
                  skip-draft-seed?: #t
                  spine-draft-fn: sfn on-commit-fn: cfn on-sync-fn: yfn
                  basin-trigger-fn: basin-fn))
           (ok? (and (fx= (mcone-spec-search-outcome-rc out) 0)
                     (not (mcone-spec-search-outcome-rolled-back? out)))))
      (set! (mcone-stream-state-entry-restore-blits st)
            (fx+ (mcone-stream-state-entry-restore-blits st) eblit))
      (when contig?
        (set! (mcone-stream-state-cross-turn-seed-waves st)
              (fx+ (mcone-stream-state-cross-turn-seed-waves st)
                   (mcone-spec-search-outcome-total-seed-waves out))))
      (when ok?
        (let* ((ctoks (mcone-spec-search-outcome-committed-tokens out))
               (digs  (mcone-spec-search-outcome-digest-chain out))
               (ldig  (if (pair? digs) (last digs) (mcone-stream-state-last-digest st))))
          (set! (mcone-stream-state-turns-executed st) (fx+ (mcone-stream-state-turns-executed st) 1))
          (when contig?
            (set! (mcone-stream-state-contiguous-turns st)
                  (fx+ (mcone-stream-state-contiguous-turns st) 1)))
          (set! (mcone-stream-state-total-committed st)
                (fx+ (mcone-stream-state-total-committed st)
                     (mcone-spec-search-outcome-total-committed-tokens out)))
          (set! (mcone-stream-state-total-spec-hits st)
                (fx+ (mcone-stream-state-total-spec-hits st)
                     (mcone-spec-search-outcome-spec-hits out)))
          (set! (mcone-stream-state-total-spec-misses st)
                (fx+ (mcone-stream-state-total-spec-misses st)
                     (mcone-spec-search-outcome-spec-misses out)))
          (set! (mcone-stream-state-rolling-history st)
                (tail-up-to (append (mcone-stream-state-rolling-history st) ctoks) hw))
          (set! (mcone-stream-state-last-frontier st) (unbox fout))
          (set! (mcone-stream-state-stream-pos st) (mcone-spec-search-outcome-final-pos out))
          (set! (mcone-stream-state-last-next-token st) (mcone-spec-search-outcome-last-next-token out))
          (set! (mcone-stream-state-last-digest st) ldig)))
      (values out contig? eblit))))

(def (mcone-stream-stats (st : mcone-stream-state))
  (hash ("turns_executed"        (mcone-stream-state-turns-executed st))
        ("contiguous_turns"      (mcone-stream-state-contiguous-turns st))
        ("stream_pos"            (mcone-stream-state-stream-pos st))
        ("total_committed"       (mcone-stream-state-total-committed st))
        ("total_spec_hits"       (mcone-stream-state-total-spec-hits st))
        ("total_spec_misses"     (mcone-stream-state-total-spec-misses st))
        ("entry_restore_blits"   (mcone-stream-state-entry-restore-blits st))
        ("cross_turn_seed_waves" (mcone-stream-state-cross-turn-seed-waves st))
        ("calibrator"            (mcone-calibrator-stats (mcone-stream-state-calibrator st)))
        ("draft"                 (mcone-draft-stats (mcone-stream-state-draft-state st)))
        ("neural_spine"          (let ((nsh (mcone-stream-state-neural-spine st)))
                                   (if (mcone-neural-spine-handle? nsh)
                                     (mcone-neural-spine-stats nsh)
                                     (hash ("active" #f)))))))
