;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Split-Limb Fixnum FNV Sealing, IEEE-754 Canonical Bit
;;; Classification, Async-Wave Modular Split Budget & Cross-Island Streaming
;;; Route Governance Policy (ADR-0131, REQ-SEAL-1..5).
;;;
;;; Strictly ZERO server imports (`RUNTIME_IMPORTS_SERVER=0`), ZERO C/Metal/CUDA
;;; edits, pure exact-integer arithmetic matching:
;;;   - `dev/proofs/lean/SplitLimbFnvSealingSafety.lean`
;;;   - `dev/proofs/quint/split-limb-fnv-sealing/split_limb_fnv_sealing.qnt`
;;;   - `dev/sysml/compiler/structural-context/split-limb-fnv-sealing.sysml`

(import (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-prime+ +u32-mask+ +u64-mask+)
        :tao3k/kontinuum/runtime/residency/explicit-frame-wave-policy
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto)

(export +fnv-offset-basis-hi+
        +fnv-offset-basis-lo+
        +fnv-prime-full+
        +fnv-prime-lo+
        +fnv-prime-shift-hi+
        +fnv-limb-mask+
        +fnv-low-twentyfour-mask+
        +fnv-full-mask+
        +fnv-max-tlo+
        +fnv-max-thi+
        +gambit-fixnum-safe-ceiling+
        +canonical-float-nan-bits+
        +seal-island-one-count+
        +seal-island-two-count+
        +seal-island-three-count+
        +seal-total-manifest-count+
        +seal-island-two-tenant-post-count+
        +seal-island-two-reaper-post-count+
        +seal-island-two-exact-post-count+
        +seal-island-two-exact-get-count+
        +seal-island-two-sse-stream-count+
        +async-wave-core-loc-ceiling+
        +server-module-hard-loc-ceiling+
        fnv-split-limb-byte-step
        fnv-split-limb-join
        fnv-split-limb-reference-byte
        fnv-split-limb-step-equiv?
        fnv-split-limb-fits-fixnum?
        canonical-float-bits
        island-two-sse-stream-routes
        island-two-route-sse-sanitized?
        island-two-route-requires-tenant-seal?
        island-two-route-operator-reaper?
        async-wave-module-split-budget-ok?
        summarize-seal-allocation-reduction)

;; Canonical 64-bit FNV-1a offset basis `#xCBF29CE484222325` split into two
;; unsigned 32-bit limbs (`hi`, `lo` in `[0, 2^32 - 1]`).
(def +fnv-offset-basis-hi+      #xCBF29CE4)
(def +fnv-offset-basis-lo+      #x84222325)

;; Canonical 64-bit FNV-1a prime `#x00000100000001B3 = 2^40 + 435`.
(def +fnv-prime-full+           +fnv64-prime+)
(def +fnv-prime-lo+             435)
(def +fnv-prime-shift-hi+       8)
(def +fnv-limb-mask+            +u32-mask+)
(def +fnv-low-twentyfour-mask+  #xFFFFFF)
(def +fnv-full-mask+            +u64-mask+)

;; Exact worst-case intermediate products across all `hi, lo in [0, 2^32 - 1]`:
;;   - `tlo <= 435 * (2^32 - 1) = 1868310773325 < 2^41`
;;   - `thi <= 435 * (2^32 - 1) + (2^24 - 1) * 256 + 434 = 1872605740799 < 2^42`
;; Both sit >= 19 bits below the 64-bit Gambit signed fixnum max `2^61 - 1`.
(def +fnv-max-tlo+              1868310773325)
(def +fnv-max-thi+              1872605740799)
(def +gambit-fixnum-safe-ceiling+ 2305843009213693951) ;; 2^61 - 1

;; Canonical quiet NaN bit pattern for IEEE-754 single-precision floats.
(def +canonical-float-nan-bits+ #x7FC00000)

;; Exact 3-island route manifest cardinalities derived from L1 `json-proto`
;; POO prototypes (`runtime/residency/manifests/*.json`, `ADR-0137`).
(def +seal-island-one-count+              +frame-island-one-count+)
(def +seal-island-two-count+              +frame-island-two-count+)
(def +seal-island-three-count+            +frame-island-three-count+)
(def +seal-total-manifest-count+          +frame-total-manifest-count+)

;; Exact Island-2 HTTP method+path surface derived from `IslandEmmuProfile.`.
(def +seal-island-two-tenant-post-count+  +frame-island-two-tenant-post-count+)
(def +seal-island-two-reaper-post-count+  +frame-island-two-reaper-post-count+)
(def +seal-island-two-exact-post-count+   +frame-island-two-exact-post-count+)
(def +seal-island-two-exact-get-count+    +frame-island-two-exact-get-count+)
(def +seal-island-two-sse-stream-count+   (length (proto-island-two-sse-stream-routes)))

;; Modular split line-count budgets derived from `GovernanceDefaultsProfile.`.
(def +async-wave-core-loc-ceiling+        (proto-governance-ref 'async-wave-core-loc-ceiling))
(def +server-module-hard-loc-ceiling+     (proto-governance-ref 'server-max-module-loc))

(def (%exact-int? v)
  (and (integer? v) (exact? v)))

;; Single-byte split-limb 2x32-bit FNV-1a-64 transition returning `(values new-hi new-lo)`.
(def (fnv-split-limb-byte-step hi lo byte)
  (let* ((lo-x  (bitwise-xor (bitwise-and lo +fnv-limb-mask+)
                             (bitwise-and byte #xFF)))
         (hi-m  (bitwise-and hi +fnv-limb-mask+))
         (tlo   (* +fnv-prime-lo+ lo-x))
         (nlo   (bitwise-and tlo +fnv-limb-mask+))
         (carry (arithmetic-shift tlo -32))
         (thi   (+ (* +fnv-prime-lo+ hi-m)
                   (arithmetic-shift (bitwise-and lo-x +fnv-low-twentyfour-mask+)
                                     +fnv-prime-shift-hi+)
                   carry))
         (nhi   (bitwise-and thi +fnv-limb-mask+)))
    (values nhi nlo)))

(def (fnv-split-limb-join hi lo)
  (bitwise-ior (arithmetic-shift (bitwise-and hi +fnv-limb-mask+) 32)
               (bitwise-and lo +fnv-limb-mask+)))

(def (fnv-split-limb-reference-byte h byte)
  (bitwise-and (* (bitwise-xor (bitwise-and h +fnv-full-mask+)
                               (bitwise-and byte #xFF))
                  +fnv-prime-full+)
               +fnv-full-mask+))

(def (fnv-split-limb-step-equiv? hi lo byte)
  (and (%exact-int? hi) (>= hi 0) (<= hi +fnv-limb-mask+)
       (%exact-int? lo) (>= lo 0) (<= lo +fnv-limb-mask+)
       (%exact-int? byte) (>= byte 0) (<= byte 255)
       (let-values (((nhi nlo) (fnv-split-limb-byte-step hi lo byte)))
         (= (fnv-split-limb-join nhi nlo)
            (fnv-split-limb-reference-byte (fnv-split-limb-join hi lo) byte)))))

(def (fnv-split-limb-fits-fixnum? hi lo byte)
  (and (%exact-int? hi) (>= hi 0) (<= hi +fnv-limb-mask+)
       (%exact-int? lo) (>= lo 0) (<= lo +fnv-limb-mask+)
       (%exact-int? byte) (>= byte 0) (<= byte 255)
       (let* ((lo-x  (bitwise-xor lo byte))
              (tlo   (* +fnv-prime-lo+ lo-x))
              (carry (arithmetic-shift tlo -32))
              (thi   (+ (* +fnv-prime-lo+ hi)
                        (arithmetic-shift (bitwise-and lo-x +fnv-low-twentyfour-mask+)
                                          +fnv-prime-shift-hi+)
                        carry)))
         (and (<= tlo +fnv-max-tlo+)
              (<= thi +fnv-max-thi+)
              (<= +fnv-max-tlo+ +gambit-fixnum-safe-ceiling+)
              (<= +fnv-max-thi+ +gambit-fixnum-safe-ceiling+)))))

;; Canonicalizes any NaN payload to quiet NaN `#x7FC00000`, keeping all non-NaN
;; IEEE-754 single-precision bit words masked to `[0, 2^32 - 1]`.
(def (canonical-float-bits raw-bits is-nan?)
  (if is-nan?
    +canonical-float-nan-bits+
    (bitwise-and raw-bits +fnv-limb-mask+)))

;; Exact Island-2 POST routes emitting F16-sanitized `text/event-stream` SSE payloads.
(def (island-two-sse-stream-routes)
  (proto-island-two-sse-stream-routes))

(def (island-two-route-sse-sanitized? method path)
  (and (string? method)
       (string? path)
       (string=? method "POST")
       (and (member path (island-two-sse-stream-routes)) #t)))

(def (island-two-route-requires-tenant-seal? method path)
  (and (string? method)
       (string? path)
       (string=? method "POST")
       (and (member path (strict-island-two-tenant-guarded-post-routes)) #t)))

(def (island-two-route-operator-reaper? method path)
  (and (string? method)
       (string? path)
       (string=? method "POST")
       (and (member path (strict-island-two-operator-post-routes)) #t)))

(def (async-wave-module-split-budget-ok? core-loc helper-loc)
  (and (%exact-int? core-loc) (> core-loc 0) (< core-loc +async-wave-core-loc-ceiling+)
       (%exact-int? helper-loc) (> helper-loc 0) (< helper-loc +async-wave-core-loc-ceiling+)
       (< core-loc +server-module-hard-loc-ceiling+)
       (< helper-loc +server-module-hard-loc-ceiling+)))

;; Exact loop allocation / transcendental call accounting per `n`-element `f32vector`:
;;   - Legacy loop: 4 bytes * 3 bignums (`xor`, `*`, `and`) = `12 * n` heap bignums,
;;     plus `2 * n` transcendental calls (`fllog` + `expt`) inside `flonum->f32-bits`.
;;   - Split-limb loop: `0` heap bignums inside the loop (`<= 1` join on exit) and
;;     `0` transcendental calls via native IEEE-754 single-precision bit extraction.
(def (summarize-seal-allocation-reduction float-count)
  (let* ((n       (if (and (%exact-int? float-count) (> float-count 0)) float-count 0))
         (leg-big (* 12 n))
         (leg-trn (* 2 n)))
    (hash ("float_count" n)
          ("byte_count" (* 4 n))
          ("legacy_loop_bignums" leg-big)
          ("split_limb_loop_bignums" 0)
          ("saved_loop_bignums" leg-big)
          ("legacy_transcendentals" leg-trn)
          ("split_limb_transcendentals" 0)
          ("saved_transcendentals" leg-trn)
          ("exit_join_bignums_max" (if (> n 0) 1 0)))))
