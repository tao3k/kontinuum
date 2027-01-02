;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme CLOS-MOP Wavefront Execution Governance & Certified Business
;;; Monitor (`runtime/wavefront/wavefront-dispatch-mop.ss`).
;;;
;;; Mirrors `dev/proofs/lean/BeyondTransformerEdvm/WavefrontBusinessInterfaceAndMopRefutationLaw.lean`
;;; (built on `LeanPoo` REV `a8cd4be`: `LeanPoo.Object.MOP` + `LeanPoo.Business.*`):
;;;   1. C4-linearized POO policy prototypes (`WavefrontDispatchPolicy.`,
;;;      `SlicedMoeWavePolicy.`, `DeviceTicketWavePolicy.`, `RoutedAttnWavePolicy.`).
;;;   2. CLOS-MOP generics (`.defgeneric` + `defmethod/tracked` + `(qualifier around)` /
;;;      `(qualifier before)` / `(qualifier after)` + `call-next-method`) enforcing:
;;;        - R1 (`wavefront-sanitize-moe-runs`): deterministic `(b, eid)` deduplication
;;;          preventing non-atomic WAW races in `mg_moe_down_slice_q4_0`.
;;;        - R2 (`wavefront-quiescent-ticket-release?`): fail-closed quiescent gate
;;;          (`async-in-flight == 0`) preventing live `tk-B` destruction before
;;;          `gpu-prog-release-tickets!`.
;;;        - R3 (`wavefront-admit-concurrent-routed-bank`): full WAW (`o_i != o_j`)
;;;          AND cross-layer RAW/WAR (`o_i not in {q_j, k_j, v_j, kept_j}` for `j != i`)
;;;          disjointness gate for 1-CB `MTLDispatchTypeConcurrent` routed attention.
;;;   3. Executable suppression monitor (`wavefront-monitor-enforce-trace`) mirroring
;;;      `LeanPoo.Business.Monitor.RuntimeMonitor.enforceTrace`.
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutexes, ZERO hardcoded machine constants.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .has? object? object-revision)
        (only-in :clan/poo/mop
                 .defgeneric .defmethod prototype
                 clos-find-generic-function)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked))

(export
  WavefrontDispatchPolicy.
  SlicedMoeWavePolicy.
  DeviceTicketWavePolicy.
  QuiescentWatermarkWavePolicy.
  GpuLifecycleWavePolicy.
  RoutedAttnWavePolicy.
  +wavefront-default-ticket-watermark+
  wavefront-sanitize-moe-runs
  wavefront-sanitize-moe-runs/fast
  wavefront-admit-concurrent-routed-bank
  wavefront-admit-concurrent-routed-bank/fast
  wavefront-quiescent-ticket-release?
  wavefront-quiescent-ticket-release?/fast
  wavefront-watermark-quiesce-needed?
  wavefront-watermark-quiesce-needed?/fast
  wavefront-lifecycle-admit-op?
  wavefront-lifecycle-admit-op?/fast
  wavefront-monitor-enforce-trace
  wavefront-dispatch-mop-stats
  reset-wavefront-dispatch-mop-stats!)

(declare (block) (standard-bindings) (extended-bindings))

;; Lock-free atomic telemetry counters mirroring LeanPoo business-monitor audits.
(def %mop-waw-dedup-suppressed    (make-atomic-fxbox 0))
(def %mop-raw-war-serial-fallback (make-atomic-fxbox 0))
(def %mop-quiescent-releases      (make-atomic-fxbox 0))
(def %mop-non-quiescent-vetoes    (make-atomic-fxbox 0))
(def %mop-before-audits           (make-atomic-fxbox 0))
(def %mop-after-audits            (make-atomic-fxbox 0))
(def %mop-fast-cache-hits         (make-atomic-fxbox 0))
(def %mop-watermark-quiesces      (make-atomic-fxbox 0))
(def %mop-lifecycle-vetoes        (make-atomic-fxbox 0))

(def +wavefront-default-ticket-watermark+ 64)

(def (wavefront-dispatch-mop-stats) => :list
  `((waw-dedup-suppressed     . ,(atomic-fxbox-ref %mop-waw-dedup-suppressed (memory-order acquire)))
    (raw-war-serial-fallbacks . ,(atomic-fxbox-ref %mop-raw-war-serial-fallback (memory-order acquire)))
    (quiescent-releases       . ,(atomic-fxbox-ref %mop-quiescent-releases (memory-order acquire)))
    (non-quiescent-vetoes     . ,(atomic-fxbox-ref %mop-non-quiescent-vetoes (memory-order acquire)))
    (mop-before-audits        . ,(atomic-fxbox-ref %mop-before-audits (memory-order acquire)))
    (mop-after-audits         . ,(atomic-fxbox-ref %mop-after-audits (memory-order acquire)))
    (fast-cache-hits          . ,(atomic-fxbox-ref %mop-fast-cache-hits (memory-order acquire)))
    (watermark-quiesces       . ,(atomic-fxbox-ref %mop-watermark-quiesces (memory-order acquire)))
    (lifecycle-vetoes         . ,(atomic-fxbox-ref %mop-lifecycle-vetoes (memory-order acquire)))))

(def (reset-wavefront-dispatch-mop-stats!) => :void
  (atomic-fxbox-set! %mop-waw-dedup-suppressed 0 (memory-order release))
  (atomic-fxbox-set! %mop-raw-war-serial-fallback 0 (memory-order release))
  (atomic-fxbox-set! %mop-quiescent-releases 0 (memory-order release))
  (atomic-fxbox-set! %mop-non-quiescent-vetoes 0 (memory-order release))
  (atomic-fxbox-set! %mop-before-audits 0 (memory-order release))
  (atomic-fxbox-set! %mop-after-audits 0 (memory-order release))
  (atomic-fxbox-set! %mop-fast-cache-hits 0 (memory-order release))
  (atomic-fxbox-set! %mop-watermark-quiesces 0 (memory-order release))
  (atomic-fxbox-set! %mop-lifecycle-vetoes 0 (memory-order release))
  (void))

;; ---------------------------------------------------------------------------
;; 1. C4-Linearized Wavefront Policy Prototypes (`LeanPoo.Object.MOP` mirror)
;; ---------------------------------------------------------------------------

(.def (WavefrontDispatchPolicy. self)
  policy-name: 'base-wave
  allow-concurrent?: #t
  require-waw-dedup?: #f
  require-quiescent-release?: #t
  require-raw-war-disjoint?: #f)

(.def (SlicedMoeWavePolicy. self [WavefrontDispatchPolicy.])
  policy-name: 'sliced-moe-wave
  require-waw-dedup?: #t)

(.def (DeviceTicketWavePolicy. self [WavefrontDispatchPolicy.])
  policy-name: 'device-ticket-wave
  require-quiescent-release?: #t)

(.def (QuiescentWatermarkWavePolicy. self [DeviceTicketWavePolicy.])
  policy-name: 'quiescent-watermark-wave
  ticket-watermark-cap: +wavefront-default-ticket-watermark+)

(.def (GpuLifecycleWavePolicy. self [WavefrontDispatchPolicy.])
  policy-name: 'gpu-lifecycle-wave
  forbid-overwrite-without-abort?: #t
  forbid-post-close-dispatch?: #t)

(.def (RoutedAttnWavePolicy. self [WavefrontDispatchPolicy.])
  policy-name: 'routed-attn-wave
  require-raw-war-disjoint?: #t)

;; ---------------------------------------------------------------------------
;; 2. R1 CLOS-MOP Generic: MoE `(b, eid)` WAW-Free Routing Sanitizer
;; ---------------------------------------------------------------------------
;; Returns `(values by-exp raw-es-ordered suppressed-count)`:
;;   - `by-exp`: hash-table mapping `eid -> list of ((b << 8) | k)` (reverse order)
;;   - `raw-es-ordered`: list of distinct active `eid`s in first-seen order
;;   - `suppressed-count`: number of duplicate `(b, eid)` pairs suppressed by R1

(.defgeneric wavefront-sanitize-moe-runs (policy B K ids-u32))

;; Base primary method: raw unguarded grouping (preserves baseline behavior if
;; explicitly invoked on `WavefrontDispatchPolicy.` for `[RED-NEG]` differential checks).
(defmethod/tracked (wavefront-sanitize-moe-runs
                     (policy (prototype WavefrontDispatchPolicy.))
                     B K ids-u32)
  (let ((B (:- B :fixnum))
        (K (:- K :fixnum))
        (ids-u32 (:- ids-u32 :u32vector))
        (by-exp (make-hash-table-eqv))
        (raw-es '()))
    (do ((b 0 (fx+ b 1))) ((fx>= b B))
      (do ((k 0 (fx+ k 1))) ((fx>= k K))
        (let* ((eid  (u32vector-ref ids-u32 (fx+ (fx* b K) k)))
               (pk   (fxior (fxarithmetic-shift-left b 8) k))
               (prev (hash-get by-exp eid)))
          (unless prev (set! raw-es (cons eid raw-es)))
          (hash-put! by-exp eid (cons pk (or prev '()))))))
    (values by-exp (reverse raw-es) 0)))

;; R1 `:around` membrane on `SlicedMoeWavePolicy.`: enforces `forbid-duplicate-token-expert`
;; so every expert `eid` sees strictly distinct tokens `b` (`0` WAW races in `mg_moe_down_slice_q4_0`).
(.defmethod (wavefront-sanitize-moe-runs
              (policy (prototype SlicedMoeWavePolicy.))
              B K ids-u32)
  (qualifier around)
  (if (not (.@ policy require-waw-dedup?))
    (call-next-method)
    (let ((B (:- B :fixnum))
          (K (:- K :fixnum))
          (ids-u32 (:- ids-u32 :u32vector))
          (by-exp (make-hash-table-eqv))
          (seen   (make-hash-table-eqv))
          (raw-es '())
          (sup    0))
      (do ((b 0 (fx+ b 1))) ((fx>= b B))
        (do ((k 0 (fx+ k 1))) ((fx>= k K))
          (let* ((eid (u32vector-ref ids-u32 (fx+ (fx* b K) k)))
                 (key (fxior (fxarithmetic-shift-left b 20) (fxand eid #xFFFFF))))
            (if (hash-key? seen key)
              (set! sup (fx+ sup 1))
              (let* ((pk   (fxior (fxarithmetic-shift-left b 8) k))
                     (prev (hash-get by-exp eid)))
                (hash-put! seen key #t)
                (unless prev (set! raw-es (cons eid raw-es)))
                (hash-put! by-exp eid (cons pk (or prev '()))))))))
      (when (fx> sup 0)
        (atomic-fxbox-fetch-add! %mop-waw-dedup-suppressed sup (memory-order relaxed)))
      (values by-exp (reverse raw-es) sup))))

;; ---------------------------------------------------------------------------
;; 3. R3 CLOS-MOP Generic: Full WAW + Cross-Layer RAW/WAR Disjointness Gate
;; ---------------------------------------------------------------------------
;; `layer-buf-specs` is a list of `#(o-bid q-bid k-bid v-bid kept-bid)` vectors
;; for the admitted layers in one 1-CB multi-layer routed attention bank.
;; Returns `'concurrent` iff `MTLDispatchTypeConcurrent` is provably race-free,
;; else `'serial` (deterministic in-CB serial order).

(.defgeneric wavefront-admit-concurrent-routed-bank (policy layer-buf-specs))

;; Base primary method: enables concurrent mode whenever `n >= 2` and policy permits.
(defmethod/tracked (wavefront-admit-concurrent-routed-bank
                     (policy (prototype WavefrontDispatchPolicy.))
                     layer-buf-specs)
  (if (and (.@ policy allow-concurrent?) (pair? layer-buf-specs) (pair? (cdr layer-buf-specs)))
    'concurrent
    'serial))

;; Helper: check BOTH pairwise WAW (`o_i == o_j`, `i != j`) AND cross-layer RAW/WAR
;; (`o_i in {q_j, k_j, v_j, kept_j}` for `j != i`).
(def (%layer-buf-specs-full-disjoint? (specs : :list)) => :boolean
  (let* ((v (list->vector specs))
         (n (vector-length v)))
    (let lp-i ((i 0))
      (if (fx>= i n)
        #t
        (let ((oi (:- (vector-ref (:- (vector-ref v i) :vector) 0) :fixnum)))
          (let lp-j ((j 0))
            (cond
              ((fx>= j n) (lp-i (fx+ i 1)))
              ((fx= i j)  (lp-j (fx+ j 1)))
              (else
               (let ((sj (:- (vector-ref v j) :vector)))
                 (if (or (fx= oi (:- (vector-ref sj 0) :fixnum))
                         (fx= oi (:- (vector-ref sj 1) :fixnum))
                         (fx= oi (:- (vector-ref sj 2) :fixnum))
                         (fx= oi (:- (vector-ref sj 3) :fixnum))
                         (fx= oi (:- (vector-ref sj 4) :fixnum)))
                   #f
                   (lp-j (fx+ j 1))))))))))))

;; R3 `:around` membrane on `RoutedAttnWavePolicy.`: overrides `:primary` to `'serial`
;; whenever ANY WAW or cross-layer RAW/WAR buffer alias exists (`routed_mode_around_membrane_sound`).
(.defmethod (wavefront-admit-concurrent-routed-bank
              (policy (prototype RoutedAttnWavePolicy.))
              layer-buf-specs)
  (qualifier around)
  (if (or (null? layer-buf-specs) (null? (cdr layer-buf-specs)))
    'serial
    (if (and (.@ policy require-raw-war-disjoint?)
             (not (%layer-buf-specs-full-disjoint? (:- layer-buf-specs :list))))
      (begin
        (atomic-fxbox-fetch-add! %mop-raw-war-serial-fallback 1 (memory-order relaxed))
        'serial)
      (call-next-method))))

;; ---------------------------------------------------------------------------
;; 4. R2 CLOS-MOP Generic: Quiescent Ticket Release Gate (`:before`/`:after`)
;; ---------------------------------------------------------------------------

(.defgeneric wavefront-quiescent-ticket-release? (policy async-in-flight))

(.defmethod (wavefront-quiescent-ticket-release?
              (policy (prototype DeviceTicketWavePolicy.))
              async-in-flight)
  (qualifier before)
  (atomic-fxbox-fetch-add! %mop-before-audits 1 (memory-order relaxed)))

(defmethod/tracked (wavefront-quiescent-ticket-release?
                     (policy (prototype DeviceTicketWavePolicy.))
                     async-in-flight)
  (if (and (.@ policy require-quiescent-release?) (fx= (:- async-in-flight :fixnum) 0))
    (begin
      (atomic-fxbox-fetch-add! %mop-quiescent-releases 1 (memory-order relaxed))
      #t)
    (begin
      (atomic-fxbox-fetch-add! %mop-non-quiescent-vetoes 1 (memory-order relaxed))
      #f)))

(.defmethod (wavefront-quiescent-ticket-release?
              (policy (prototype DeviceTicketWavePolicy.))
              async-in-flight)
  (qualifier after)
  (atomic-fxbox-fetch-add! %mop-after-audits 1 (memory-order relaxed)))

;; ---------------------------------------------------------------------------
;; 4b. CLOS-MOP Generics: Ticket Watermark & GPU Lifecycle Guards
;; ---------------------------------------------------------------------------

(.defgeneric wavefront-watermark-quiesce-needed? (policy unreleased-count))

(defmethod/tracked (wavefront-watermark-quiesce-needed?
                     (policy (prototype QuiescentWatermarkWavePolicy.))
                     unreleased-count)
  (let* ((cap (if (and (.has? policy ticket-watermark-cap)
                       (fixnum? (.@ policy ticket-watermark-cap)))
                (:- (.@ policy ticket-watermark-cap) :fixnum)
                +wavefront-default-ticket-watermark+))
         (need? (fx>= (:- unreleased-count :fixnum) (fxmax 1 cap))))
    (when need?
      (atomic-fxbox-fetch-add! %mop-watermark-quiesces 1 (memory-order relaxed)))
    need?))

(.defgeneric wavefront-lifecycle-admit-op? (policy closed? slot-occupied? op))

(defmethod/tracked (wavefront-lifecycle-admit-op?
                     (policy (prototype GpuLifecycleWavePolicy.))
                     closed? slot-occupied? op)
  (let ((ok? (cond
               ((eq? op 'close) #t)
               (closed? #f)
               ((and (eq? op 'fork-cone) slot-occupied?) #f)
               (else #t))))
    (unless ok?
      (atomic-fxbox-fetch-add! %mop-lifecycle-vetoes 1 (memory-order relaxed)))
    ok?))

;; ---------------------------------------------------------------------------
;; 5. Revision-Checked O(1) CLOS Hot-Path Dispatchers
;;    (`LeanPoo.Proof.Gerbil.RuntimeCacheAlignment` & `:clan/poo/object`)
;; ---------------------------------------------------------------------------
;; Eliminates ~610 us CLOS reflection AND ~76 us `clos-generic-generation`
;; POO slot-lookup overhead on steady-state GPU wave hot paths via O(1)
;; `(object-revision gf)` (~15 ns compiled, 0 B/op), while automatically
;; falling back to full CLOS effective-method dispatch whenever a custom child
;; prototype is passed or any downstream `.defmethod` / `defmethod/tracked`
;; mutates the generic binding (incrementing `object-revision`)!

(def %gf-moe-sanitize   (clos-find-generic-function 'wavefront-sanitize-moe-runs))
(def %rev0-moe-sanitize (object-revision %gf-moe-sanitize))

(def %gf-routed-admit   (clos-find-generic-function 'wavefront-admit-concurrent-routed-bank))
(def %rev0-routed-admit (object-revision %gf-routed-admit))

(def %gf-ticket-rel     (clos-find-generic-function 'wavefront-quiescent-ticket-release?))
(def %rev0-ticket-rel   (object-revision %gf-ticket-rel))

(def %gf-wm-quiesce     (clos-find-generic-function 'wavefront-watermark-quiesce-needed?))
(def %rev0-wm-quiesce   (object-revision %gf-wm-quiesce))

(def %gf-lifecycle      (clos-find-generic-function 'wavefront-lifecycle-admit-op?))
(def %rev0-lifecycle    (object-revision %gf-lifecycle))

(def (%sanitize-moe-runs-dedup-fast (B : :fixnum) (K : :fixnum) (ids-u32 : :u32vector))
  (let ((by-exp (make-hash-table-eqv))
        (seen   (make-hash-table-eqv))
        (raw-es '())
        (sup    0))
    (do ((b 0 (fx+ b 1))) ((fx>= b B))
      (do ((k 0 (fx+ k 1))) ((fx>= k K))
        (let* ((eid (u32vector-ref ids-u32 (fx+ (fx* b K) k)))
               (key (fxior (fxarithmetic-shift-left b 20) (fxand eid #xFFFFF))))
          (if (hash-key? seen key)
            (set! sup (fx+ sup 1))
            (let* ((pk   (fxior (fxarithmetic-shift-left b 8) k))
                   (prev (hash-get by-exp eid)))
              (hash-put! seen key #t)
              (unless prev (set! raw-es (cons eid raw-es)))
              (hash-put! by-exp eid (cons pk (or prev '()))))))))
    (when (fx> sup 0)
      (atomic-fxbox-fetch-add! %mop-waw-dedup-suppressed sup (memory-order relaxed)))
    (values by-exp (reverse raw-es) sup)))

(def (wavefront-sanitize-moe-runs/fast policy (B : :fixnum) (K : :fixnum) (ids-u32 : :u32vector))
  (if (and (eq? policy SlicedMoeWavePolicy.)
           (fx= (object-revision %gf-moe-sanitize) %rev0-moe-sanitize))
    (begin
      (atomic-fxbox-fetch-add! %mop-fast-cache-hits 1 (memory-order relaxed))
      (%sanitize-moe-runs-dedup-fast B K ids-u32))
    (wavefront-sanitize-moe-runs policy B K ids-u32)))

(def (wavefront-admit-concurrent-routed-bank/fast policy (layer-buf-specs : :list))
  (if (and (eq? policy RoutedAttnWavePolicy.)
           (fx= (object-revision %gf-routed-admit) %rev0-routed-admit))
    (begin
      (atomic-fxbox-fetch-add! %mop-fast-cache-hits 1 (memory-order relaxed))
      (cond
        ((or (null? layer-buf-specs) (null? (cdr layer-buf-specs)))
         'serial)
        ((%layer-buf-specs-full-disjoint? layer-buf-specs)
         'concurrent)
        (else
         (atomic-fxbox-fetch-add! %mop-raw-war-serial-fallback 1 (memory-order relaxed))
         'serial)))
    (wavefront-admit-concurrent-routed-bank policy layer-buf-specs)))

(def (wavefront-quiescent-ticket-release?/fast policy (async-in-flight : :fixnum)) => :boolean
  (if (and (eq? policy DeviceTicketWavePolicy.)
           (fx= (object-revision %gf-ticket-rel) %rev0-ticket-rel))
    (begin
      (atomic-fxbox-fetch-add! %mop-fast-cache-hits 1 (memory-order relaxed))
      (atomic-fxbox-fetch-add! %mop-before-audits 1 (memory-order relaxed))
      (let ((ok? (fx= async-in-flight 0)))
        (if ok?
          (atomic-fxbox-fetch-add! %mop-quiescent-releases 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! %mop-non-quiescent-vetoes 1 (memory-order relaxed)))
        (atomic-fxbox-fetch-add! %mop-after-audits 1 (memory-order relaxed))
        ok?))
    (and (wavefront-quiescent-ticket-release? policy async-in-flight) #t)))

(def (wavefront-watermark-quiesce-needed?/fast policy (unreleased-count : :fixnum)) => :boolean
  (if (and (eq? policy QuiescentWatermarkWavePolicy.)
           (fx= (object-revision %gf-wm-quiesce) %rev0-wm-quiesce))
    (begin
      (atomic-fxbox-fetch-add! %mop-fast-cache-hits 1 (memory-order relaxed))
      (let ((need? (fx>= unreleased-count +wavefront-default-ticket-watermark+)))
        (when need?
          (atomic-fxbox-fetch-add! %mop-watermark-quiesces 1 (memory-order relaxed)))
        need?))
    (and (wavefront-watermark-quiesce-needed? policy unreleased-count) #t)))

(def (wavefront-lifecycle-admit-op?/fast policy (closed? : :boolean)
                                         (slot-occupied? : :boolean) (op : :symbol)) => :boolean
  (if (and (eq? policy GpuLifecycleWavePolicy.)
           (fx= (object-revision %gf-lifecycle) %rev0-lifecycle))
    (begin
      (atomic-fxbox-fetch-add! %mop-fast-cache-hits 1 (memory-order relaxed))
      (let ((ok? (cond
                   ((eq? op 'close) #t)
                   (closed? #f)
                   ((and (eq? op 'fork-cone) slot-occupied?) #f)
                   (else #t))))
        (unless ok?
          (atomic-fxbox-fetch-add! %mop-lifecycle-vetoes 1 (memory-order relaxed)))
        ok?))
    (and (wavefront-lifecycle-admit-op? policy closed? slot-occupied? op) #t)))

;; ---------------------------------------------------------------------------
;; 6. Executable Business Monitor (`LeanPoo.Business.Monitor.enforceTrace`)
;; ---------------------------------------------------------------------------
;; Suppression monitor over an untrusted list of wavefront events:
;;   - `decide-auth-fn`: `(state event) -> boolean`
;;   - `step-fn`:        `(state event) -> new-state-or-#f`
;; Returns `(values final-state accepted-list rejected-list)`.

(def (wavefront-monitor-enforce-trace decide-auth-fn step-fn init-state (stream : :list))
  (let lp ((st init-state) (rem stream) (acc '()) (rej '()))
    (if (null? rem)
      (values st (reverse acc) (reverse rej))
      (let ((ev (car rem)))
        (if (decide-auth-fn st ev)
          (let ((nxt (step-fn st ev)))
            (if nxt
              (lp nxt (cdr rem) (cons ev acc) rej)
              (lp st (cdr rem) acc (cons ev rej))))
          (lp st (cdr rem) acc (cons ev rej)))))))
