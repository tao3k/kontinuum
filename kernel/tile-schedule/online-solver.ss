;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware-Agnostic Online Joint Continuation Schedule Solver & Execution Plan
;;; Lowering (`kernel/tile-schedule`, Foundation B, RFC 0002).
;;;
;;; Bridges the offline `ContinuationSchedule.lean` / `OnlineContinuationSchedule.lean`
;;; cost & page-budget equations (`./funcs.ss`) directly into `kontinuum-serve`
;;; with ZERO platform-specific Metal dependencies (composable with POO profiles).
;;;
;;; Drives online runtime decisions:
;;;   1. Backend hardware tile profile (`metal` / `cuda` / `ascend` / `cpu`) ->
;;;      lowered `online-exec-plan` (`pack-group-width`, `prefill-chunk`, `det-gemm`).
;;;   2. Per-cut joint `(layout, dispatch-width)` optimization (`solve-online-cut-plan`):
;;;      evaluates `('keep, 'replay) x ('serial, 'adaptive-best)` via
;;;      `evaluate-layout-trace` using live measured prefill/decode telemetry and
;;;      live KV arena slab residency.

(import "./funcs.ss")

(export (struct-out hw-tile-profile)
        (struct-out online-exec-plan)
        backend-tile-profile
        synthesize-device-exec-plan
        solve-online-cut-plan)

;;; Hardware-agnostic backend tile & latency prior profile.
(defstruct hw-tile-profile
  ((backend-name              : :string)
   (pack-group-width          : :fixnum)
   (default-prefill-us-per-tok : :integer)
   (default-decode-us-per-wave : :integer)
   (cow-setup-us              : :integer)
   (cow-restore-us            : :integer)
   (pair-tax-keep-pct         : :fixnum)
   (pair-tax-replay-pct       : :fixnum))
  final: #t)

;;; Lowered hardware-agnostic online execution plan (runtime successor to `metal-exec-plan`).
(defstruct online-exec-plan
  ((backend-name       : :string)
   (feasible?          : :boolean)
   (cut-policy         : :symbol)   ; 'keep | 'replay
   (dispatch-width     : :symbol)   ; 'serial | 'paired | 'wait-paired
   (pack-group-width   : :fixnum)
   (prefill-chunk      : :fixnum)
   (det-gemm           : :fixnum)
   (solved-cost-us     : :integer)
   (baseline-replay-us : :integer)
   (estimated-saved-us : :integer)
   (peak-pages         : :integer)
   (wait-for-orphan?   : :boolean))
  final: #t)

(def (backend-tile-profile (backend-name : :string))
  => hw-tile-profile
  (cond
   ((string=? backend-name "metal")
    (make-hw-tile-profile "metal" 8 45 14000 25 35 18 22))
   ((string=? backend-name "cuda")
    (make-hw-tile-profile "cuda" 8 20 8000 20 30 15 20))
   ((string=? backend-name "ascend")
    (make-hw-tile-profile "ascend" 8 28 10000 22 32 16 21))
   (else
    ;; Portable Linux/macOS CPU fallback
    (make-hw-tile-profile backend-name 4 450 85000 30 40 25 30))))

;;; Synthesize the initial lowered `online-exec-plan` at server startup from the
;;; active hardware backend and KV arena capacity.
(def (synthesize-device-exec-plan (backend-name : :string)
                                  (arena-blocks : :fixnum)
                                  (max-batch : :fixnum)
                                  (prefill-chunk : :fixnum)
                                  (tokens-per-block : :fixnum))
  => online-exec-plan
  (let* ((prof (backend-tile-profile backend-name))
         (tpb (fxmax 1 tokens-per-block))
         (max-pf-by-arena (fxmax 32 (fx* (fxmax 2 (fxquotient arena-blocks 2)) tpb)))
         (eff-chunk (fxmax 32 (fxmin prefill-chunk max-pf-by-arena)))
         (pack-w (fxmin (hw-tile-profile-pack-group-width prof) (fxmax 1 max-batch))))
    (solve-online-cut-plan
      "auto" #t backend-name arena-blocks 0 32 tpb
      (fxmin 2 (fxmax 1 max-batch)) 0 0 0 eff-chunk pack-w)))

;;; Real online continuation-aware joint solver driven by `evaluate-layout-trace`
;;; (`kernel/tile-schedule/funcs.ss`, mirroring `ContinuationSchedule.lean`).
(def (solve-online-cut-plan (mode : :string)
                            (has-contract? : :boolean)
                            (backend-name : :string)
                            (arena-blocks : :fixnum)
                            (live-blocks : :fixnum)
                            (clause-tokens : :fixnum)
                            (tokens-per-block : :fixnum)
                            (active-count : :fixnum)
                            (inflight-slots : :fixnum)
                            (live-pf-us-per-tok : :integer)
                            (live-dec-us-per-wave : :integer)
                            (prefill-chunk : :fixnum)
                            (pack-width-override :? :fixnum := #f))
  => online-exec-plan
  (let* ((prof (backend-tile-profile backend-name))
         (pack-w (or pack-width-override (hw-tile-profile-pack-group-width prof)))
         (tpb (fxmax 1 tokens-per-block))
         (pf-us (if (> live-pf-us-per-tok 0)
                  live-pf-us-per-tok
                  (hw-tile-profile-default-prefill-us-per-tok prof)))
         (dec-us (if (> live-dec-us-per-wave 0)
                   live-dec-us-per-wave
                   (hw-tile-profile-default-decode-us-per-wave prof)))
         (setup-us (hw-tile-profile-cow-setup-us prof))
         (restore-us (hw-tile-profile-cow-restore-us prof))
         (cl-toks (fxmax 16 clause-tokens))
         ;; Exact KV slab footprint model:
         ;;   saved-pages: private slabs retained by keeping the COW clause cut
         ;;   lane-pages: private decode working slabs per active lane
         ;;   orphan-pages: slabs transiently pinned by double-buffered in-flight slot
         (saved-pages (fxmax 2 (fxquotient (fx+ cl-toks tpb -1) tpb)))
         (lane-keep 2)
         (lane-replay 2)
         (orphans (if (fx> inflight-slots 1) 2 0))
         (orphan-wait-us (quotient dec-us 2))
         (forward-us (* cl-toks pf-us))
         (replay-extra-us (max 200 (* cl-toks pf-us)))
         (suffix-us (* 6 dec-us))
         (ptax-keep (quotient (* suffix-us (hw-tile-profile-pair-tax-keep-pct prof)) 100))
         (ptax-replay (quotient (* (+ replay-extra-us suffix-us)
                                   (hw-tile-profile-pair-tax-replay-pct prof))
                                100))
         (ready (fxmax 1 active-count))
         (eff-base (+ live-blocks (fx* 2 (fxmax 0 (fx- ready 2)))))
         (cold-peak (+ eff-base lane-keep))
         (windows (list (vector ready orphans orphan-wait-us #t))))
    (let-values (((r-ser-ok? r-ser-us r-ser-pk _rw0 _rws0)
                  (evaluate-layout-trace
                    forward-us setup-us restore-us replay-extra-us suffix-us
                    ptax-keep ptax-replay
                    eff-base saved-pages lane-keep lane-replay
                    cold-peak arena-blocks 'replay 'serial windows))
                 ((r-best-ok? r-best-us r-best-pk r-best-wait? r-best-ws)
                  (evaluate-layout-trace
                    forward-us setup-us restore-us replay-extra-us suffix-us
                    ptax-keep ptax-replay
                    eff-base saved-pages lane-keep lane-replay
                    cold-peak arena-blocks 'replay 'adaptive-best windows))
                 ((k-best-ok? k-best-us k-best-pk k-best-wait? k-best-ws)
                  (evaluate-layout-trace
                    forward-us setup-us restore-us replay-extra-us suffix-us
                    ptax-keep ptax-replay
                    eff-base saved-pages lane-keep lane-replay
                    cold-peak arena-blocks 'keep 'adaptive-best windows)))
      (let* ((r-w (if (pair? r-best-ws) (car r-best-ws) 'serial))
             (k-w (if (pair? k-best-ws) (car k-best-ws) 'serial))
             (base-us (cond
                       (r-ser-ok? r-ser-us)
                       (r-best-ok? r-best-us)
                       (else (+ forward-us restore-us replay-extra-us suffix-us)))))
        (cond
         ((or (not has-contract?) (string=? mode "always-replay"))
          (let* ((sol-us (if r-best-ok? r-best-us base-us))
                 (saved (max 0 (- base-us sol-us))))
            (make-online-exec-plan
              backend-name r-best-ok? 'replay r-w pack-w prefill-chunk 1
              sol-us base-us saved (if r-best-ok? r-best-pk r-ser-pk) r-best-wait?)))
         ((string=? mode "always-keep")
          (let* ((sol-us (if k-best-ok? k-best-us base-us))
                 (saved (max 0 (- base-us sol-us))))
            (make-online-exec-plan
              backend-name k-best-ok? 'keep k-w pack-w prefill-chunk 1
              sol-us base-us saved k-best-pk k-best-wait?)))
         ;; "auto": exact joint optimality over `(layout, width)` from `evaluate-layout-trace`
         ((and k-best-ok? r-best-ok?)
          (if (<= k-best-us r-best-us)
            (make-online-exec-plan
              backend-name #t 'keep k-w pack-w prefill-chunk 1
              k-best-us base-us (max 0 (- base-us k-best-us)) k-best-pk k-best-wait?)
            (make-online-exec-plan
              backend-name #t 'replay r-w pack-w prefill-chunk 1
              r-best-us base-us (max 0 (- base-us r-best-us)) r-best-pk r-best-wait?)))
         (k-best-ok?
          (make-online-exec-plan
            backend-name #t 'keep k-w pack-w prefill-chunk 1
            k-best-us base-us (max 0 (- base-us k-best-us)) k-best-pk k-best-wait?))
         (r-best-ok?
          (make-online-exec-plan
            backend-name #t 'replay r-w pack-w prefill-chunk 1
            r-best-us base-us (max 0 (- base-us r-best-us)) r-best-pk r-best-wait?))
         (else
          ;; Tight-arena graceful degradation: never retain extra cut slabs under OOM pressure.
          (make-online-exec-plan
            backend-name #f 'replay 'serial pack-w prefill-chunk 1
            base-us base-us 0 (max r-ser-pk k-best-pk) #f)))))))
