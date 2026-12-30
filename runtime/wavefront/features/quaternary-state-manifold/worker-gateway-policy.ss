;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/worker-gateway-policy
;;; Feature:   `(wavefront +quaternary-state-manifold)` — Pure Functional Laws
;;;            for Worker-Hosted `Tier-1` Probe Admission (`WTC-1`), Monotonic
;;;            Worker-to-Coordinator Cold-Expert Trim Telemetry Merge (`WTC-2`),
;;;            and Live Multi-Turn `Bucket-3` Split-Merkle Cadence Driving (`WTC-3`).
;;;
;;; Strictly pure functional-first Scheme (zero C/FFI, zero side effects, `< 90 LOC`),
;;; verified bit-for-bit against Lean 4 `WorkerTier1TrimAndCadenceLaw.lean` via
;;; Zero-JSON C-ABI differential equivalence (`kont_eq_*`).

(export
  +wtc-max-prompt-bytes+
  +wtc-max-lemma-bytes+
  worker-tier1-probe-admission
  worker-trim-snapshot-accept?
  gateway-bucket3-cadence-step
  gateway-bucket3-cadence-step-unpack)

(declare (block) (standard-bindings) (extended-bindings))

(def +wtc-max-prompt-bytes+ 4096)
(def +wtc-max-lemma-bytes+  256)

;; Law `WTC-1`: Fail-closed worker-side admission for `+op-idwr-full-tier1-probe+`.
;; Returns `1` iff the worker is idle, loaded, healthy, and payload bounds hold; `0` otherwise.
(def (worker-tier1-probe-admission
       (shutting-down? : :boolean)
       (slot-loaded? : :boolean)
       (prog-ready? : :boolean)
       (active-turns : :fixnum)
       (vm-pressure : :fixnum)
       (prompt-bytes : :fixnum)
       (lemma-bytes : :fixnum)
       (max-prompt-bytes : :fixnum := +wtc-max-prompt-bytes+)
       (max-lemma-bytes : :fixnum := +wtc-max-lemma-bytes+)) => :fixnum
  (if (or shutting-down?
          (not slot-loaded?)
          (not prog-ready?)
          (fx> active-turns 0)
          (fx> vm-pressure 0)
          (fx<= prompt-bytes 0)
          (fx<= lemma-bytes 0)
          (fx> prompt-bytes max-prompt-bytes)
          (fx> lemma-bytes max-lemma-bytes))
    0
    1))

;; Law `WTC-2`: Monotonic non-regressing validation for merging a worker-resident
;; `cold_expert_trim` telemetry snapshot into coordinator `/health` & `/v1/telemetry`.
(def (worker-trim-snapshot-accept?
       (prev-trims : :fixnum)
       (prev-bytes-mib : :fixnum)
       (prev-spans : :fixnum)
       (cand-trims : :fixnum)
       (cand-async : :fixnum)
       (cand-sync : :fixnum)
       (cand-urgent : :fixnum)
       (cand-bytes-mib : :fixnum)
       (cand-spans : :fixnum)) => :boolean
  (and (fx>= cand-trims 0)
       (fx>= cand-async 0)
       (fx>= cand-sync 0)
       (fx>= cand-urgent 0)
       (fx>= cand-bytes-mib 0)
       (fx>= cand-spans 0)
       (fx= (fx+ cand-async cand-sync) cand-trims)
       (fx<= cand-urgent cand-sync)
       (fx<= prev-trims cand-trims)
       (fx<= prev-bytes-mib cand-bytes-mib)
       (fx<= prev-spans cand-spans)))

;; Law `WTC-3`: Exact Euclidean `Bucket-3` Split-Merkle cadence step over a burst
;; of `emitted-tokens` decoded tokens. Returns `0` fail-closed on invalid `BFL-2`
;; cadence bounds; otherwise packs `((cuts-added * 512 + tokens-after) * 2) + 1`.
(def (gateway-bucket3-cadence-step
       (tokens-before : :fixnum)
       (cut-interval : :fixnum)
       (tail-limit : :fixnum)
       (emitted-tokens : :fixnum)) => :fixnum
  (if (or (fx<= cut-interval 0)
          (fx<= tail-limit cut-interval)
          (fx> tail-limit 256)
          (fx< tokens-before 0)
          (fx< emitted-tokens 0))
    0
    (let* ((total      (fx+ tokens-before emitted-tokens))
           (cuts-added (fxquotient total cut-interval))
           (toks-after (fxmodulo total cut-interval)))
      (fx+ (fx* (fx+ (fx* cuts-added 512) toks-after) 2) 1))))

;; Unpack `gateway-bucket3-cadence-step` into `(values valid? cuts-added tokens-after)`.
(def (gateway-bucket3-cadence-step-unpack (packed : :fixnum))
  (if (or (fx<= packed 0) (not (fx= (fxand packed 1) 1)))
    (values #f 0 0)
    (let* ((body (fxquotient packed 2))
           (cuts (fxquotient body 512))
           (rem  (fxmodulo body 512)))
      (values #t cuts rem))))
