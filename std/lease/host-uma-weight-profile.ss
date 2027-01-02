;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/lease/host-uma-weight-profile
;;;
;;; Formally verified Read-Only `mmap` Sparse-MoE Active Working-Set Estimator
;;; (`HostUmaWeightResidencyEstimator.`, `UM-2a..2c`, `[RED-NEG-UM-8..10]`).
;;;
;;; Verified in:
;;;   - `CrossProcessUmaWindowServerGuardSafety.lean` (`UM-2a..2c`, `0 sorry`, `0 axiom`)
;;;   - `IcsCrossProcessUmaWindowServerGuardSpec.lean` (`12/12` Quint, `10` delta mutants)
;;;
;;; Strictly Tier-1 `std/` (`STD_IMPORTS_HIGHER=0`): uses ONLY sanctioned Tier-1
;;; `HostStorageCap.` bounded prefix read (`<= 64 KiB`) + `std/ops/binary-cursor-ops`
;;; GGUF v2/v3 KV scanner. ZERO `mmap`, ZERO Metal allocation, ZERO C FFI, ZERO
;;; model-name heuristics, ZERO raw `box`/mutex!

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ object?)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        (only-in :tao3k/kontinuum/std/protocols/dispatch-guard
                 make-clos-revision-guard clos-dispatch-guard-coherent?)
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 gguf-header-valid?
                 gguf-read-header
                 gguf-scan-kv!
                 gguf-read-string
                 u8-ref-u32-le
                 u8-ref-u64-le))

(export
  +host-uma-default-dense-floor-pct+
  +host-uma-default-hot-expert-burst-factor+
  +host-uma-default-anti-spoof-weight-floor-pct+
  +host-uma-default-gguf-header-probe-bytes+
  (struct-out host-uma-weight-profile)
  HostUmaWeightResidencyEstimator.
  host-uma-verified-sparse-moe?
  host-uma-verified-sparse-moe?$clos-generic
  host-uma-verified-sparse-moe?-guarded
  host-uma-compute-weight-profile
  host-uma-compute-weight-profile$clos-generic
  host-uma-compute-weight-profile-guarded
  host-uma-elastic-working-set-mib
  host-uma-pressure-throttle-pct
  host-uma-effective-elastic-budget-mib
  host-uma-select-elastic-residency
  host-uma-probe-gguf-header-moe
  host-uma-probe-gguf-weight-profile
  host-uma-weight-profile-fault-count
  reset-host-uma-weight-profile-fault-count!
  host-uma-weight-profile-slot-dependencies)

(def +host-uma-default-dense-floor-pct+            15)
(def +host-uma-default-hot-expert-burst-factor+     3)
(def +host-uma-default-anti-spoof-weight-floor-pct+ 25)
(def +host-uma-default-gguf-header-probe-bytes+ 65536)

(def +host-uma-weight-profile-faults+ (make-atomic-fxbox 0))

(def (host-uma-weight-profile-fault-count) => :fixnum
  (atomic-fxbox-ref +host-uma-weight-profile-faults+ (memory-order acquire)))

(def (reset-host-uma-weight-profile-fault-count!) => :void
  (atomic-fxbox-swap! +host-uma-weight-profile-faults+ 0 (memory-order acquire-release))
  (void))

(def (%record-profile-fault! _e) => :void
  (atomic-fxbox-fetch-add! +host-uma-weight-profile-faults+ 1 (memory-order acquire-release))
  (void))

;; Exact declarative residency profile (`SparseMoEWeightProfile` in Lean 4).
(defstruct host-uma-weight-profile
  ((file-mib                    : :fixnum)
   (kv-scratch-mib              : :fixnum)
   (committed-pool-mib          : :fixnum)
   (active-weights-mib          : :fixnum)
   (active-working-set-mib      : :fixnum)
   (read-only-mmap?             : :boolean)
   (per-expert-sliced-gpu?      : :boolean)
   (verified-sparse-moe?        : :boolean)
   (expert-count                : :fixnum)
   (expert-used-count           : :fixnum)
   (arch-name                   : :string))
  transparent: #t final: #t)

;; Pure POO Prototype for Read-Only `mmap` Sparse-MoE Active Working-Set Accounting.
(.def HostUmaWeightResidencyEstimator.
  policy-id:                  'host-uma-readonly-mmap-sparse-moe-estimator
  dense-floor-pct:            +host-uma-default-dense-floor-pct+
  hot-expert-burst-factor:    +host-uma-default-hot-expert-burst-factor+
  anti-spoof-weight-floor-pct: +host-uma-default-anti-spoof-weight-floor-pct+
  header-probe-bytes:         +host-uma-default-gguf-header-probe-bytes+)

(.defgeneric host-uma-verified-sparse-moe?
  (estimator read-only-mmap? per-expert-sliced-gpu? expert-count expert-used-count))

(.defgeneric host-uma-compute-weight-profile
  (estimator file-mib kv-scratch-mib read-only-mmap? per-expert-sliced-gpu? expert-count expert-used-count arch-name))

(def (%ceil-div (a : :integer) (b : :integer)) => :fixnum
  (if (<= b 0)
    0
    (let ((q (quotient (+ (max 0 a) (- b 1)) b)))
      (if (fixnum? q) (:- q :fixnum) (fxmax 0 0)))))

(def (%host-uma-verified-sparse-moe-core
       read-only-mmap? per-expert-sliced-gpu? expert-count expert-used-count) => :boolean
  (and (and read-only-mmap? #t)
       (and per-expert-sliced-gpu? #t)
       (fixnum? expert-count)
       (fixnum? expert-used-count)
       (fx>= expert-count 2)
       (fx>= expert-used-count 1)
       (fx< expert-used-count expert-count)))

(def (%host-uma-compute-weight-profile-core
       est file-mib kv-scratch-mib read-only-mmap? per-expert-sliced-gpu?
       expert-count expert-used-count arch-name) => host-uma-weight-profile
  (let* ((f-mib   (fxmax 0 (if (fixnum? file-mib) file-mib 0)))
         (k-mib   (fxmax 0 (if (fixnum? kv-scratch-mib) kv-scratch-mib 0)))
         (ec      (fxmax 0 (if (fixnum? expert-count) expert-count 0)))
         (eu      (fxmax 0 (if (fixnum? expert-used-count) expert-used-count 0)))
         (mmap?   (and read-only-mmap? #t))
         (sliced? (and per-expert-sliced-gpu? #t))
         (arch    (if (string? arch-name) arch-name ""))
         (sparse? (host-uma-verified-sparse-moe?-guarded est mmap? sliced? ec eu))
         (comm    (fx+ f-mib k-mib))
         (act-w
           (if (not sparse?)
             f-mib
             (let* ((d-pct  (fxmin 100 (fxmax 0 (.@ est dense-floor-pct))))
                    (f-pct  (fxmin 100 (fxmax 0 (.@ est anti-spoof-weight-floor-pct))))
                    (burst  (fxmax 1 (.@ est hot-expert-burst-factor)))
                    (d-flr  (%ceil-div (* f-mib d-pct) 100))
                    (r-sh   (fxmax 0 (fx- f-mib d-flr)))
                    (hot-e  (fxmin ec (fx* eu burst)))
                    (hot-r  (%ceil-div (* r-sh hot-e) ec))
                    (a-flr  (%ceil-div (* f-mib f-pct) 100)))
               (fxmin f-mib (fxmax a-flr (fx+ d-flr hot-r))))))
         (act-ws  (fx+ act-w k-mib)))
    (make-host-uma-weight-profile
      f-mib k-mib comm act-w act-ws mmap? sliced? sparse? ec eu arch)))

(.defmethod (host-uma-verified-sparse-moe?
              (_est (prototype HostUmaWeightResidencyEstimator.))
              read-only-mmap? per-expert-sliced-gpu? expert-count expert-used-count)
  (%host-uma-verified-sparse-moe-core
    read-only-mmap? per-expert-sliced-gpu? expert-count expert-used-count))

(.defmethod (host-uma-compute-weight-profile
              (est (prototype HostUmaWeightResidencyEstimator.))
              file-mib kv-scratch-mib read-only-mmap? per-expert-sliced-gpu? expert-count expert-used-count arch-name)
  (%host-uma-compute-weight-profile-core
    est file-mib kv-scratch-mib read-only-mmap? per-expert-sliced-gpu?
    expert-count expert-used-count arch-name))

(def %host-uma-verified-sparse-moe-guard
  (make-clos-revision-guard host-uma-verified-sparse-moe?$clos-generic))
(def %host-uma-compute-weight-profile-guard
  (make-clos-revision-guard host-uma-compute-weight-profile$clos-generic))

(def (host-uma-verified-sparse-moe?-guarded
       est read-only-mmap? per-expert-sliced-gpu? expert-count expert-used-count)
  (if (and (object? est) (clos-dispatch-guard-coherent? %host-uma-verified-sparse-moe-guard))
    (%host-uma-verified-sparse-moe-core
      read-only-mmap? per-expert-sliced-gpu? expert-count expert-used-count)
    (host-uma-verified-sparse-moe?
      est read-only-mmap? per-expert-sliced-gpu? expert-count expert-used-count)))

(def (host-uma-compute-weight-profile-guarded
       est file-mib kv-scratch-mib read-only-mmap? per-expert-sliced-gpu?
       expert-count expert-used-count arch-name)
  (if (and (object? est)
           (clos-dispatch-guard-coherent? %host-uma-compute-weight-profile-guard)
           (clos-dispatch-guard-coherent? %host-uma-verified-sparse-moe-guard))
    (%host-uma-compute-weight-profile-core
      est file-mib kv-scratch-mib read-only-mmap? per-expert-sliced-gpu?
      expert-count expert-used-count arch-name)
    (host-uma-compute-weight-profile
      est file-mib kv-scratch-mib read-only-mmap? per-expert-sliced-gpu?
      expert-count expert-used-count arch-name)))

;; Scale-invariant elastic working set (MiB) at burst multiplier `b in {1, 2, 3}` (`EA-1`, `EA-2`):
;; strictly derived from GGUF file size, dense spine floor, `min(E, b*K)/E`, and KV — ZERO hardcoded GiB!
(def (host-uma-elastic-working-set-mib
       (file-mib : :fixnum)
       (kv-mib : :fixnum)
       (dense-pct : :fixnum)
       (expert-count : :fixnum)
       (expert-used : :fixnum)
       (burst : :fixnum)) => :fixnum
  (let* ((f     (fxmax 0 file-mib))
         (v     (fxmax 0 kv-mib))
         (dp    (fxmin 100 (fxmax 0 dense-pct)))
         (ec    (fxmax 1 expert-count))
         (eu    (fxmax 0 expert-used))
         (b     (fxmax 1 burst))
         (d-flr (%ceil-div (* f dp) 100))
         (r-sh  (fxmax 0 (fx- f d-flr)))
         (hot-e (fxmin ec (fx* eu b)))
         (hot-r (%ceil-div (* r-sh hot-e) ec))
         (w     (fxmin f (fxmax d-flr (fx+ d-flr hot-r)))))
    (fx+ w v)))

(def (host-uma-pressure-throttle-pct (pressure-lvl : :fixnum) (swapout-pps : :fixnum)) => :fixnum
  (cond
    ((or (fx>= pressure-lvl 2) (fx> swapout-pps 0)) 0)
    ((fx= pressure-lvl 1) 75)
    (else 100)))

(def (host-uma-effective-elastic-budget-mib
       (cap-mib : :fixnum)
       (eff-avail-mib : :fixnum)
       (margin-mib : :fixnum)
       (pressure-lvl : :fixnum)
       (swapout-pps : :fixnum)) => :fixnum
  (let* ((live-h (fxmax 0 (fx- eff-avail-mib margin-mib)))
         (raw-b  (fxmin (fxmax 0 cap-mib) live-h))
         (th     (host-uma-pressure-throttle-pct pressure-lvl swapout-pps)))
    (:- (quotient (* raw-b th) 100) :fixnum)))

;; Machine-proportional elastic residency regime selector (`EA-1..EA-3`, ZERO hardcoded GiB!).
;; Returns `(values regime eff-burst eff-ws-mib)`.
(def (host-uma-select-elastic-residency
       (wp : host-uma-weight-profile)
       (cap-mib : :fixnum)
       (eff-avail-mib : :fixnum)
       (margin-mib : :fixnum)
       (pressure-lvl : :fixnum)
       (swapout-pps : :fixnum)
       estimator: (est : :t := HostUmaWeightResidencyEstimator.))
  (using (p wp :- host-uma-weight-profile)
    (if (not p.verified-sparse-moe?)
      (values 'dense-full 0 p.committed-pool-mib)
      (let* ((dp     (fxmin 100 (fxmax 0 (.@ est dense-floor-pct))))
             (full-m p.committed-pool-mib)
             (live-h (fxmax 0 (fx- eff-avail-mib margin-mib)))
             (bud    (host-uma-effective-elastic-budget-mib cap-mib eff-avail-mib margin-mib pressure-lvl swapout-pps))
             (ws3    (host-uma-elastic-working-set-mib p.file-mib p.kv-scratch-mib dp p.expert-count p.expert-used-count 3))
             (ws2    (host-uma-elastic-working-set-mib p.file-mib p.kv-scratch-mib dp p.expert-count p.expert-used-count 2))
             (ws1    (host-uma-elastic-working-set-mib p.file-mib p.kv-scratch-mib dp p.expert-count p.expert-used-count 1)))
        (cond
          ((and (fx= pressure-lvl 0) (fx= swapout-pps 0)
                (fx<= full-m cap-mib) (fx<= full-m live-h))
           (values 'inram-full 0 full-m))
          ((fx<= ws3 bud) (values 'elastic-warm 3 ws3))
          ((fx<= ws2 bud) (values 'elastic-compact 2 ws2))
          ((fx<= ws1 bud) (values 'elastic-min 1 ws1))
          (else           (values 'reject-insufficient 1 ws1)))))))

(def (%str-suffix? (s : :string) (suf : :string)) => :boolean
  (let ((sn (string-length s))
        (kn (string-length suf)))
    (and (fx>= sn kn)
         (let lp ((i 0))
           (cond
             ((fx>= i kn) #t)
             ((char=? (string-ref s (fx+ (fx- sn kn) i)) (string-ref suf i))
              (lp (fx+ i 1)))
             (else #f))))))

(def (%read-gguf-uint-value (buf : :u8vector) (vtype : :fixnum) (vpos : :fixnum) (lim : :fixnum)) => :fixnum
  (cond
    ((and (or (fx= vtype 4) (fx= vtype 5)) (fx<= (fx+ vpos 4) lim))
     (let ((v (u8-ref-u32-le buf vpos)))
       (if (and (fixnum? v) (fx>= v 0)) (:- v :fixnum) 0)))
    ((and (fx= vtype 10) (fx<= (fx+ vpos 8) lim))
     (let ((v (u8-ref-u64-le buf vpos)))
       (if (and (integer? v) (>= v 0) (fixnum? v)) (:- v :fixnum) 0)))
    ((and (fx= vtype 2) (fx<= (fx+ vpos 2) lim))
     (fx+ (u8vector-ref buf vpos) (fxarithmetic-shift-left (u8vector-ref buf (fx+ vpos 1)) 8)))
    ((and (fx= vtype 0) (fx<= (fx+ vpos 1) lim))
     (u8vector-ref buf vpos))
    (else 0)))

;; Read ONLY the leading `<= 64 KiB` of a GGUF file via sanctioned `HostStorageCap.`
;; to extract `(values arch-name expert-count expert-used-count)`.
;; Any missing, truncated, non-GGUF, or unreadable file fails closed to `("" 0 0)`!
(def (host-uma-probe-gguf-header-moe
       (gguf-path : :string)
       estimator: (est : :t := HostUmaWeightResidencyEstimator.))
  (if (or (fx= (string-length gguf-path) 0)
          (not (host-storage-file-exists? gguf-path)))
    (values "" 0 0)
    (with-catch
      (lambda (e) (%record-profile-fault! e) (values "" 0 0))
      (lambda ()
        (let ((fsz (host-storage-file-size gguf-path)))
          (if (< fsz 24)
            (values "" 0 0)
            (let* ((want (min fsz (fxmax 64 (.@ est header-probe-bytes))))
                   (buf  (make-u8vector want 0))
                   (port (host-storage-open-input-file (list path: gguf-path)))
                   (got  (try
                           (let lp ((off 0))
                             (if (fx>= off want)
                               off
                               (let ((n (host-port-read-subu8vector! buf off want port)))
                                 (if (or (not (fixnum? n)) (fx<= n 0))
                                   off
                                   (lp (fx+ off n))))))
                           (finally (host-port-close-input! port)))))
              (if (or (fx< got 24) (not (gguf-header-valid? buf)))
                (values "" 0 0)
                (let-values (((_ver _ntens nkvs) (gguf-read-header buf)))
                  (let ((arch "")
                        (ec   0)
                        (eu   0))
                    (gguf-scan-kv! buf got nkvs
                      (lambda (k vt vp lim)
                        (cond
                          ((and (string=? k "general.architecture") (fx= vt 8))
                           (let-values (((sv _np) (gguf-read-string buf lim vp)))
                             (when (string? sv) (set! arch sv))))
                          ((or (and (fx> (string-length arch) 0)
                                    (string=? k (string-append arch ".expert_count")))
                               (and (fx= (string-length arch) 0)
                                    (%str-suffix? k ".expert_count")))
                           (set! ec (%read-gguf-uint-value buf vt vp lim)))
                          ((or (and (fx> (string-length arch) 0)
                                    (string=? k (string-append arch ".expert_used_count")))
                               (and (fx= (string-length arch) 0)
                                    (%str-suffix? k ".expert_used_count")))
                           (set! eu (%read-gguf-uint-value buf vt vp lim))))
                        ;; Stop scanning immediately once all three MoE keys are resolved
                        ;; (avoids ever scanning multi-MB `tokenizer.ggml.tokens` arrays!).
                        (not (and (fx> (string-length arch) 0) (fx> ec 0) (fx> eu 0)))))
                    (values arch ec eu)))))))))))

;; End-to-end bounded GGUF residency profile probe (`UM-2a`):
;; measures `file-mib` + `kv-scratch-mib` and probes verified MoE header metadata.
;; Fail-closed default: `per-expert-sliced-gpu?: #f` because monolithic packed-3D
;; `MTLBuffer` bindings cause Apple IOGPU to wire 100% of every bound expert tensor!
(def (host-uma-probe-gguf-weight-profile
       (gguf-path : :string)
       (kv-scratch-mib : :fixnum)
       read-only-mmap?:        (mmap?   : :boolean := #t)
       per-expert-sliced-gpu?: (sliced? : :boolean := #f)
       estimator:              (est     : :t       := HostUmaWeightResidencyEstimator.))
  => host-uma-weight-profile
  (let* ((fbytes (with-catch
                   (lambda (e) (%record-profile-fault! e) 0)
                   (lambda ()
                     (if (host-storage-file-exists? gguf-path)
                       (host-storage-file-size gguf-path)
                       0))))
         (file-mib (fxmax 1 (quotient (+ fbytes 1048575) 1048576))))
    (let-values (((arch ec eu)
                  (if mmap?
                    (host-uma-probe-gguf-header-moe gguf-path estimator: est)
                    (values "" 0 0))))
      (host-uma-compute-weight-profile-guarded est file-mib kv-scratch-mib mmap? sliced? ec eu arch))))

(def (host-uma-weight-profile-slot-dependencies
       (est : :t := HostUmaWeightResidencyEstimator.)) => :list
  (let-values (((_res deps)
                (trace-slot-dependencies
                  (lambda ()
                    (list (.@ est policy-id)
                          (.@ est dense-floor-pct)
                          (.@ est hot-expert-burst-factor)
                          (.@ est anti-spoof-weight-floor-pct)
                          (.@ est header-probe-bytes))))))
    deps))
