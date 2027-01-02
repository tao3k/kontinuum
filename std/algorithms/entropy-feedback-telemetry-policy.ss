;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source-of-Truth Policy for Closed-Loop In-Silicon Entropy Feedback
;;; Horizon Governance and Bounded Worker Acceleration Telemetry
;;; (`std/algorithms/entropy-feedback-telemetry-policy.ss`).
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI, ZERO mutable globals, ZERO host paths.

(export
  +entropy-calm-max-mbits+
  +entropy-surprisal-min-mbits+
  +entropy-high-margin-min-milli+
  +entropy-low-margin-max-milli+
  +entropy-fail-closed-mbits+
  +telemetry-payload-max-bytes+
  silicon-entropy-sample-fresh?
  silicon-entropy-sanitize-mbits
  silicon-entropy-ewma-step
  entropy-feedback-govern-gamma
  wiring-progress-clamp-advised
  telemetry-snapshot-admissible?)

(def +entropy-calm-max-mbits+        1000)
(def +entropy-surprisal-min-mbits+   3500)
(def +entropy-high-margin-min-milli+ 2000)
(def +entropy-low-margin-max-milli+  250)
(def +entropy-fail-closed-mbits+     16000)
(def +telemetry-payload-max-bytes+   8192)

;; Strict monotonic GPU wave-nonce freshness predicate:
;; rejects stale or replayed sensor samples whenever `gpu-waves <= last-seen-waves`.
(def (silicon-entropy-sample-fresh?
       (gpu-waves : :fixnum)
       (last-seen-waves : :fixnum))
  => :boolean
  (and (fx>= last-seen-waves 0)
       (fx> gpu-waves last-seen-waves)))

;; Fail-closed entropy sanitizer (in milli-bits):
;; non-finite, negative, or out-of-range readings clamp to `+entropy-fail-closed-mbits+`.
(def (silicon-entropy-sanitize-mbits
       (finite? : :boolean)
       (raw-mbits : :fixnum))
  => :fixnum
  (if (and finite?
           (fx>= raw-mbits 0)
           (fx<= raw-mbits +entropy-fail-closed-mbits+))
    raw-mbits
    +entropy-fail-closed-mbits+))

;; Asymmetric fail-closed integer EWMA over milli-bits:
;;   - First valid reading initializes EWMA directly;
;;   - High surprisal (`> 3500` mbits) snaps upward in `0` waves;
;;   - Calm waves decay smoothly `(3 * prev + sample) / 4` to avoid jitter.
(def (silicon-entropy-ewma-step
       (valid? : :boolean)
       (prev-ewma-mbits : :fixnum)
       (sample-mbits : :fixnum))
  => :fixnum
  (let ((s (silicon-entropy-sanitize-mbits #t sample-mbits)))
    (cond
      ((not valid?) s)
      ((fx> s +entropy-surprisal-min-mbits+)
       (fxmax (fxmax 0 prev-ewma-mbits) s))
      (else
       (fxquotient (fx+ (fx* 3 (fxmax 0 prev-ewma-mbits)) s) 4)))))

;; Closed-loop silicon entropy wave-horizon controller strictly bounded in `[0, max-gamma]`:
;;   - Preserves baseline adaptive gamma law when sensor poll is stale (`fresh? = #f`);
;;   - On fresh high-surprisal (`h-ewma > 3500` mbits) or near-tie ambiguity
;;     (`margin < 250` milli) with partial rollback (`n-acc < batch-b`), contracts
;;     horizon immediately (`<= max(1, cur-gamma / 2)`) to cut wasted verify compute;
;;   - On fresh calm/high-margin spans (`h-ewma <= 1000` mbits, `margin >= 2000` milli)
;;     with strong acceptance (`n-acc >= 2`, `2 * n-acc >= batch-b`), steps horizon
;;     aggressively (`>= cur-gamma + 2`) while respecting `[1, max-gamma]`.
(def (entropy-feedback-govern-gamma
       (cur-gamma : :fixnum)
       (n-acc : :fixnum)
       (batch-b : :fixnum)
       (max-gamma : :fixnum)
       (fresh? : :boolean)
       (h-ewma-mbits : :fixnum)
       (margin-milli : :fixnum))
  => :fixnum
  (if (fx<= max-gamma 0)
    0
    (let* ((cg  (fxmax 1 cur-gamma))
           (raw (cond
                  ((fx= n-acc batch-b) (fx* cg 2))
                  ((fx>= (fx* n-acc 2) batch-b) (fx+ cur-gamma 1))
                  ((fx<= n-acc 1) 1)
                  (else n-acc)))
           (adj (if (not fresh?)
                  raw
                  (cond
                    ((and (fx< n-acc batch-b)
                          (or (fx> h-ewma-mbits +entropy-surprisal-min-mbits+)
                              (fx< margin-milli +entropy-low-margin-max-milli+)))
                     (fxmin raw (fxmax 1 (fxquotient cg 2))))
                    ((and (fx<= h-ewma-mbits +entropy-calm-max-mbits+)
                          (fx>= margin-milli +entropy-high-margin-min-milli+)
                          (fx>= n-acc 2)
                          (fx>= (fx* n-acc 2) batch-b))
                     (fxmax raw (fx+ cg 2)))
                    (else raw)))))
      (fxmin max-gamma (fxmax 1 adj)))))

;; Monotonic bounded PTE-wiring progress update (`0 <= advised <= total`).
(def (wiring-progress-clamp-advised
       (cur-advised : :fixnum)
       (delta-mb : :fixnum)
       (total-mb : :fixnum))
  => :fixnum
  (let ((tot (fxmax 0 total-mb))
        (cur (fxmax 0 cur-advised))
        (inc (fxmax 0 delta-mb)))
    (fxmin tot (fx+ cur inc))))

;; Fail-closed admissibility check for worker-to-coordinator acceleration
;; telemetry snapshots: bounded RPC payload (`<= 4096 B`), monotonic wiring
;; progress (`0 <= advised-mb <= total-mb`), and non-negative silicon counters.
(def (telemetry-snapshot-admissible?
       (payload-bytes : :fixnum)
       (advised-mb : :fixnum)
       (total-mb : :fixnum)
       (skipped-blocks : :fixnum)
       (eval-blocks : :fixnum)
       (anchor-blocks : :fixnum))
  => :boolean
  (and (fx>= payload-bytes 0)
       (fx<= payload-bytes +telemetry-payload-max-bytes+)
       (fx>= total-mb 0)
       (fx>= advised-mb 0)
       (fx<= advised-mb total-mb)
       (fx>= skipped-blocks 0)
       (fx>= eval-blocks 0)
       (fx>= anchor-blocks 0)))
