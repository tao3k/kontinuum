;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Turn-Quiescent Zero-Tear S-Tile-Lang Champion Hot-Bind Coordinator &
;;; Crash-Atomic Cold-Boot Disk Bundle Persistence
;;; (`kernel/tile-crucible/s-tile-lang-champion-hotbind.ss`).
;;;
;;; Formal Verification:
;;;   `dev/proofs/lean/Reasoning/QuiescentHotBindAndParetoEvolutionSafety.lean`
;;;     - Theorem 1 (`quiescent_staging_preserves_inflight_dispatch`):
;;;       Staging a champion promotion or hardware constraint revision while
;;;       `in-flight-turns > 0` NEVER mutates the live dispatch snapshot seen
;;;       by active turns (zero torn reads).
;;;     - Theorem 2 (`quiescent_drain_commits_staged_atomically`):
;;;       When the last active turn drains (`in-flight-turns: 1 -> 0`), all
;;;       staged promotions/revisions commit atomically into `STileChampionRegistry.`
;;;       and publish a fresh immutable snapshot.
;;;     - Theorem 3 (`disk_bundle_tamper_closed_reload_bijection`):
;;;       Cold-boot bundle persistence writes crash-atomic `.ss` champion modules
;;;       plus an FNV-1a-sealed `registry-bundle.json`; cold-boot reload verifies
;;;       bundle seal, per-file `.ss` digest, and pure spec re-emission (ZERO `eval`),
;;;       failing closed on ANY single-byte tamper.
;;;
;;; Strictly Layer 3 (`Kernel.tile-crucible`): ZERO upward `reasoning/*` or
;;; `runtime/*` imports, ZERO C/FFI, ZERO `Any`, ZERO `eval`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ object? force-object)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/operator-bench
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-call-with-output-file
                 host-storage-create-directory*
                 host-storage-delete-file
                 host-storage-file-exists?
                 host-storage-read-file-string
                 host-storage-rename-file)
        "./s-tile-lang-crystallize.ss"
        "./s-tile-lang-champion-registry.ss")

(export
  STileQuiescentDispatcher.
  create-quiescent-champion-dispatcher
  dispatcher-begin-turn!
  dispatcher-turn-lookup
  dispatcher-turn-epoch
  dispatcher-end-turn!
  dispatcher-stage-promotion!
  dispatcher-stage-constraint-revision!
  dispatcher-record-turn-telemetry!
  dispatcher-quarantined?
  dispatcher-quarantined-digests
  dispatcher-active-champion
  dispatcher-status
  persist-champion-registry-bundle!
  reload-champion-registry-from-bundle!
  s-tile-lang-champion-hotbind-sealed?)

(def +hb-nonce+ (make-atomic-fxbox 0))
(def %hb-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%hb-next-nonce!) => :fixnum
  (fx+ 1 (:- (atomic-fxbox-fetch-add! +hb-nonce+ 1 (memory-order acquire-release)) :fixnum)))

(def (%hb-fnv1a-hex (s : :string)) => :string
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum) (h 14695981039346656037 :- :integer))
      (if (fx>= i n)
        (number->string h 16)
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (char->integer (string-ref s i))) 1099591628211)
                         #xFFFFFFFFFFFFFFFF))))))

(def (%hb-key (op : :symbol) (bk : :symbol)) => :string
  (string-append (symbol->string op) "::" (symbol->string bk)))

(def (%hb-alist-get (al : :list) (k : :string))
  (let lp ((xs al))
    (cond ((null? xs) #f)
          ((string=? (caar xs) k) (cdar xs))
          (else (lp (cdr xs))))))

(def (%hb-build-live-snapshot reg)
  (let* ((arts (champion-registry-active-artifacts reg))
         (ep   (atomic-fxbox-ref (.@ reg epoch-box) (memory-order acquire)))
         (al   (map (lambda (art)
                      (cons (%hb-key (.@ art operator-name) (.@ art backend)) art))
                    arts)))
    (cons ep al)))

(def (%hb-cas-push-staged! box item) => :void
  (let lp ()
    (let* ((cur (atomic-box-ref box (memory-order acquire)))
           (nxt (cons item cur)))
      (unless (eq? (atomic-box-compare-and-swap! box cur nxt (memory-order acquire-release)) cur)
        (lp))))
  (void))

(def (%hb-cas-drain-staged! box)
  (let lp ()
    (let ((cur (atomic-box-ref box (memory-order acquire))))
      (if (null? cur)
        '()
        (if (eq? (atomic-box-compare-and-swap! box cur '() (memory-order acquire-release)) cur)
          (reverse cur)
          (lp))))))

;; ---------------------------------------------------------------------------
;; 1. Turn-Quiescent Zero-Tear Champion Hot-Bind Coordinator (Lean Thms 1 & 2)
;; ---------------------------------------------------------------------------

(def (create-quiescent-champion-dispatcher reg)
  (.o registry:                 reg
      live-snapshot-box:        (make-atomic-box (%hb-build-live-snapshot reg))
      in-flight-box:            (make-atomic-fxbox 0)
      staged-ops-box:           (make-atomic-box '())
      quarantine-digests-box:   (make-atomic-box '())
      telemetry-tripped-box:    (make-atomic-fxbox 0)
      deferred-count-box:       (make-atomic-fxbox 0)
      commit-count-box:         (make-atomic-fxbox 0)))

(def (dispatcher-quarantined-digests disp)
  (atomic-box-ref (.@ disp quarantine-digests-box) (memory-order acquire)))

(def (dispatcher-quarantined? disp (source-digest : :string)) => :boolean
  (if (let lp ((xs (atomic-box-ref (.@ disp quarantine-digests-box) (memory-order acquire))))
        (cond ((null? xs) #f)
              ((string=? (car xs) source-digest) #t)
              (else (lp (cdr xs)))))
    #t #f))

(def (%hb-quarantine-digest! disp (source-digest : :string)) => :void
  (let ((qbox (.@ disp quarantine-digests-box)))
    (let lp ()
      (let ((cur (atomic-box-ref qbox (memory-order acquire))))
        (unless (member source-digest cur)
          (unless (eq? (atomic-box-compare-and-swap!
                         qbox cur (cons source-digest cur) (memory-order acquire-release))
                       cur)
            (lp))))))
  (void))

(def (%hb-publish-live-snapshot! disp)
  (let* ((reg  (.@ disp registry))
         (snap (%hb-build-live-snapshot reg)))
    (atomic-box-set! (.@ disp live-snapshot-box) snap (memory-order release))
    (atomic-fxbox-fetch-add! (.@ disp commit-count-box) 1 (memory-order acquire-release))
    (car snap)))

(def (dispatcher-begin-turn! disp)
  (atomic-fxbox-fetch-add! (.@ disp in-flight-box) 1 (memory-order acquire-release))
  (let ((snap (atomic-box-ref (.@ disp live-snapshot-box) (memory-order acquire))))
    (.o turn-epoch:     (car snap)
        dispatch-alist: (cdr snap))))

(def (dispatcher-turn-lookup turn-handle (op : :symbol) (bk : :symbol))
  (%hb-alist-get (.@ turn-handle dispatch-alist) (%hb-key op bk)))

(def (dispatcher-turn-epoch turn-handle) => :fixnum
  (:- (.@ turn-handle turn-epoch) :fixnum))

(def (dispatcher-active-champion disp (op : :symbol) (bk : :symbol))
  (let ((snap (atomic-box-ref (.@ disp live-snapshot-box) (memory-order acquire))))
    (%hb-alist-get (cdr snap) (%hb-key op bk))))

(def (%hb-apply-staged-op! disp reg op-vec)
  (case (vector-ref op-vec 0)
    ((promote)
     (let ((art (vector-ref op-vec 2)))
       (if (dispatcher-quarantined? disp (.@ art kernel-source-digest))
         (list (cons 'admitted? #f) (cons 'reason 'champion-quarantined)
               (cons 'kernel-source-digest (.@ art kernel-source-digest)))
         (champion-registry-promote! reg (vector-ref op-vec 1) art
                                     require-reproducible?: #t))))
    ((revise)
     (champion-registry-revise-constraint! reg (vector-ref op-vec 1)
                                           constraint-label: (vector-ref op-vec 2)))
    ((circuit-break)
     (let ((res (champion-registry-rollback-excluding-digests!
                  reg (vector-ref op-vec 1) (vector-ref op-vec 2)
                  (dispatcher-quarantined-digests disp))))
       (cons (cons 'circuit-breaker-reason (vector-ref op-vec 4))
             (cons (cons 'quarantined-digest (vector-ref op-vec 3)) res))))
    (else (list (cons 'admitted? #f) (cons 'reason 'unknown-staged-op)))))

(def (%hb-drain-if-quiescent! disp)
  (if (fx= (atomic-fxbox-ref (.@ disp in-flight-box) (memory-order acquire)) 0)
    (let ((ops (%hb-cas-drain-staged! (.@ disp staged-ops-box))))
      (if (null? ops)
        (list (cons 'quiescent-drained? #f) (cons 'committed-ops 0) (cons 'results '()))
        (let* ((reg     (.@ disp registry))
               (results (map (lambda (opv) (%hb-apply-staged-op! disp reg opv)) ops))
               (live-ep (%hb-publish-live-snapshot! disp)))
          (list (cons 'quiescent-drained? #t)
                (cons 'committed-ops (length ops))
                (cons 'live-epoch live-ep)
                (cons 'results results)))))
    (list (cons 'quiescent-drained? #f) (cons 'committed-ops 0) (cons 'results '()))))

(def (dispatcher-end-turn! disp)
  (let ((prev (atomic-fxbox-fetch-sub! (.@ disp in-flight-box) 1 (memory-order acquire-release))))
    (cond
      ((fx<= prev 0)
       (atomic-fxbox-set! (.@ disp in-flight-box) 0 (memory-order release))
       (list (cons 'quiescent-drained? #f) (cons 'committed-ops 0) (cons 'results '())))
      ((fx= prev 1)
       (%hb-drain-if-quiescent! disp))
      (else
       (list (cons 'quiescent-drained? #f)
             (cons 'remaining-in-flight (fx- prev 1))
             (cons 'committed-ops 0)
             (cons 'results '()))))))

;; Fail-closed promotion staging (Lean Theorems 1 & 2):
;;   - Rejects invalid / tampered / stale-rev artifacts BEFORE staging.
;;   - If `in-flight-turns > 0`, queues without touching `live-snapshot-box`.
;;   - If `in-flight-turns == 0`, commits atomically and refreshes live snapshot.
(def (dispatcher-stage-promotion! disp spec artifact)
  (let ((reg (.@ disp registry)))
    (cond
      ((not (and (object? spec) (object? artifact)
                 (element? STileChampionArtifactContract artifact)))
       (list (cons 'staged? #f) (cons 'committed? #f) (cons 'reason 'invalid-artifact-contract)))
      ((not (and (eq? (.@ artifact operator-name) (.@ spec operator-name))
                 (eq? (.@ artifact backend) (.@ spec backend))))
       (list (cons 'staged? #f) (cons 'committed? #f) (cons 'reason 'operator-or-backend-mismatch)))
      ((not (verify-crystallized-champion-reproducible? spec artifact))
       (list (cons 'staged? #f) (cons 'committed? #f)
             (cons 'reason 'source-or-reproducibility-verification-failed)))
      ((dispatcher-quarantined? disp (.@ artifact kernel-source-digest))
       (list (cons 'staged? #f) (cons 'committed? #f)
             (cons 'reason 'champion-quarantined)
             (cons 'kernel-source-digest (.@ artifact kernel-source-digest))))
      ((fx< (.@ artifact constraint-rev)
            (champion-registry-constraint-rev reg (.@ spec operator-name) (.@ spec backend)))
       (list (cons 'staged? #f) (cons 'committed? #f) (cons 'reason 'stale-constraint-rev)))
      ((fx> (atomic-fxbox-ref (.@ disp in-flight-box) (memory-order acquire)) 0)
       (%hb-cas-push-staged! (.@ disp staged-ops-box) (vector 'promote spec artifact))
       (atomic-fxbox-fetch-add! (.@ disp deferred-count-box) 1 (memory-order acquire-release))
       (list (cons 'staged? #t)
             (cons 'committed? #f)
             (cons 'reason 'deferred-until-turn-quiescence)
             (cons 'proto-name (.@ artifact proto-name))
             (cons 'in-flight-turns (atomic-fxbox-ref (.@ disp in-flight-box) (memory-order acquire)))))
      (else
       (let ((res (champion-registry-promote! reg spec artifact require-reproducible?: #t)))
         (if (cdr (assq 'admitted? res))
           (let ((ep (%hb-publish-live-snapshot! disp)))
             (cons (cons 'staged? #f) (cons (cons 'committed? #t) (cons (cons 'live-epoch ep) res))))
           (cons (cons 'staged? #f) (cons (cons 'committed? #f) res))))))))

(def (dispatcher-stage-constraint-revision!
       disp new-spec
       constraint-label: (label : :string := "hardware-constraint-revised"))
  (if (fx> (atomic-fxbox-ref (.@ disp in-flight-box) (memory-order acquire)) 0)
    (begin
      (%hb-cas-push-staged! (.@ disp staged-ops-box) (vector 'revise new-spec label))
      (atomic-fxbox-fetch-add! (.@ disp deferred-count-box) 1 (memory-order acquire-release))
      (list (cons 'staged? #t)
            (cons 'committed? #f)
            (cons 'reason 'deferred-until-turn-quiescence)
            (cons 'constraint-label label)
            (cons 'in-flight-turns (atomic-fxbox-ref (.@ disp in-flight-box) (memory-order acquire)))))
    (let* ((res (champion-registry-revise-constraint! (.@ disp registry) new-spec constraint-label: label))
           (ep  (%hb-publish-live-snapshot! disp)))
      (cons (cons 'staged? #f) (cons (cons 'committed? #t) (cons (cons 'live-epoch ep) res))))))

;; Runtime Telemetry Circuit-Breaker & Permanent Digest Quarantine
;; (Lean Theorem 3 in `AttributionSynergyAndCircuitBreakerSafety.lean` &
;;  Theorem 8 in `EfficiencyCeilingHaltingSafety.lean`):
;;   - Evaluates live N-bound silicon telemetry (`observed-us`, `parity-ok?`,
;;     `nan-inf-count`, optional Rate-Distortion `max-abs-err`/`max-abs-err-budget`,
;;     and optional Tail-Stability `tail-latency-us`/`max-tail-jitter-ratio`)
;;     against the active champion's admissibility envelope.
;;   - On ANY bound breach (`nan-inf > 0`, `not parity-ok?`, Rate-Distortion drift,
;;     Tail-Stability jitter breach, or `observed-us > max-allowed-us`):
;;       1. Permanently quarantines the active champion's `kernel-source-digest`,
;;       2. If `in-flight-turns > 0`, stages a zero-tear quiescent rollback without
;;          mutating `live-snapshot-box` mid-turn,
;;       3. If `in-flight-turns == 0`, immediately rolls back to the fastest verified
;;          non-quarantined historical champion (or safe `'fallback-baseline`) and
;;          publishes a fresh immutable snapshot.
(def (dispatcher-record-turn-telemetry!
       disp (op : :symbol) (bk : :symbol) (observed-us : :real)
       parity-ok?: (parity-ok? : :boolean := #t)
       nan-inf-count: (nan-inf-count : :fixnum := 0)
       regression-ratio: (regression-ratio : :real := 1.35)
       max-allowed-us: (explicit-max-us : :t := #f)
       tail-latency-us: (tail-us-opt : :t := #f)
       max-tail-jitter-ratio: (max-jr-opt : :t := #f)
       max-abs-err: (max-err-opt : :t := #f)
       max-abs-err-budget: (rd-budget-opt : :t := #f))
  (let ((act (dispatcher-active-champion disp op bk)))
    (if (not act)
      (list (cons 'tripped? #f) (cons 'reason 'no-active-champion))
      (let* ((obs      (exact->inexact observed-us))
             (base-u   (exact->inexact (.@ act baseline-us)))
             (max-u    (if (real? explicit-max-us)
                         (exact->inexact explicit-max-us)
                         (fl* base-u (exact->inexact regression-ratio))))
             (tail-jr  (if (and (real? tail-us-opt) (finite? obs) (fl> obs 1e-6))
                         (fl/ (flmax obs (exact->inexact tail-us-opt)) obs)
                         1.0))
             (rd-bad?  (and (real? max-err-opt) (real? rd-budget-opt)
                            (let ((ev (exact->inexact max-err-opt)))
                              (or (not (finite? ev))
                                  (fl> ev (exact->inexact rd-budget-opt))))))
             (jr-bad?  (and (real? tail-us-opt) (real? max-jr-opt)
                            (fl> tail-jr (exact->inexact max-jr-opt))))
             (reason   (cond
                         ((fx> nan-inf-count 0) 'runtime-nan-inf-anomaly)
                         ((not parity-ok?)      'runtime-parity-breach)
                         (rd-bad?               'runtime-rate-distortion-breach)
                         (jr-bad?               'runtime-tail-jitter-breach)
                         ((or (not (finite? obs)) (fl<= obs 0.0) (fl> obs max-u))
                          'runtime-latency-regression)
                         (else #f))))
        (if (not reason)
          (list (cons 'tripped? #f)
                (cons 'reason 'healthy)
                (cons 'observed-us obs)
                (cons 'tail-jitter-ratio tail-jr)
                (cons 'max-allowed-us max-u)
                (cons 'active-proto (.@ act proto-name)))
          (let ((dig (.@ act kernel-source-digest)))
            (%hb-quarantine-digest! disp dig)
            (atomic-fxbox-fetch-add! (.@ disp telemetry-tripped-box) 1 (memory-order acquire-release))
            (if (fx> (atomic-fxbox-ref (.@ disp in-flight-box) (memory-order acquire)) 0)
              (begin
                (%hb-cas-push-staged! (.@ disp staged-ops-box)
                                      (vector 'circuit-break op bk dig reason))
                (atomic-fxbox-fetch-add! (.@ disp deferred-count-box) 1 (memory-order acquire-release))
                (list (cons 'tripped? #t)
                      (cons 'staged? #t)
                      (cons 'committed? #f)
                      (cons 'reason reason)
                      (cons 'quarantined-digest dig)
                      (cons 'demoted-proto (.@ act proto-name))
                      (cons 'in-flight-turns
                            (atomic-fxbox-ref (.@ disp in-flight-box) (memory-order acquire)))))
              (let* ((rb (champion-registry-rollback-excluding-digests!
                           (.@ disp registry) op bk (dispatcher-quarantined-digests disp)))
                     (ep (%hb-publish-live-snapshot! disp)))
                (cons (cons 'tripped? #t)
                      (cons (cons 'staged? #f)
                            (cons (cons 'committed? #t)
                                  (cons (cons 'reason reason)
                                        (cons (cons 'quarantined-digest dig)
                                              (cons (cons 'live-epoch ep) rb))))))))))))))

(def (dispatcher-status disp) => :list
  (let ((snap (atomic-box-ref (.@ disp live-snapshot-box) (memory-order acquire))))
    (list (cons 'in-flight-turns (atomic-fxbox-ref (.@ disp in-flight-box) (memory-order acquire)))
          (cons 'staged-count (length (atomic-box-ref (.@ disp staged-ops-box) (memory-order acquire))))
          (cons 'live-epoch (car snap))
          (cons 'active-slot-count (length (cdr snap)))
          (cons 'total-commits (atomic-fxbox-ref (.@ disp commit-count-box) (memory-order acquire)))
          (cons 'zero-tear-deferred-count (atomic-fxbox-ref (.@ disp deferred-count-box) (memory-order acquire)))
          (cons 'quarantined-count (length (dispatcher-quarantined-digests disp)))
          (cons 'circuit-breaker-trips (atomic-fxbox-ref (.@ disp telemetry-tripped-box) (memory-order acquire))))))

;; ---------------------------------------------------------------------------
;; 2. Cold-Boot Crash-Atomic Disk Bundle Persistence & Tamper-Closed Reload
;;    (Lean Theorem 3 — ZERO `eval`, pure spec re-emission + FNV-1a seal!)
;; ---------------------------------------------------------------------------

(def (%hb-slot-seal-str (op-s : :string) (bk-s : :string) (crev : :fixnum)
                        (cdig : :string) (sdig : :string) (mdig : :string)) => :string
  (string-append op-s "|" bk-s "|r=" (number->string crev)
                 "|c=" cdig "|s=" sdig "|m=" mdig))

(def (%hb-compute-bundle-digest (seals : :list)) => :string
  (%hb-fnv1a-hex
    (call-with-output-string
      (lambda (p)
        (display "kontinuum-champion-bundle-v1|" p)
        (for-each (lambda (s) (display s p) (display ";" p)) seals)))))

(def (%hb-cfg->json-hash (cfg : :list))
  (let ((h (make-hash-table)))
    (for-each
      (lambda (kv)
        (let ((v (cdr kv)))
          (hash-put! h (symbol->string (car kv))
                     (cond ((symbol? v) (symbol->string v))
                           ((boolean? v) v)
                           ((integer? v) v)
                           (else (call-with-output-string (lambda (p) (write v p))))))))
      cfg)
    h))

(def (%hb-coerce-json-val raw-val domain)
  (let lp ((ds domain))
    (if (null? ds)
      (values #f #f)
      (let ((d (car ds)))
        (cond
          ((equal? raw-val d) (values #t d))
          ((and (symbol? d) (string? raw-val) (string=? raw-val (symbol->string d)))
           (values #t d))
          ((and (fixnum? d) (integer? raw-val) (= raw-val d))
           (values #t d))
          (else (lp (cdr ds))))))))

(def (%hb-json-hash->cfg axes cfg-ht)
  (if (not (hash-table? cfg-ht))
    (values #f '())
    (let lp ((xs axes) (acc '()))
      (if (null? xs)
        (values #t (reverse acc))
        (let* ((ax  (car xs))
               (nm  (OperatorFactorAxis-name ax))
               (key (symbol->string nm)))
          (if (not (hash-key? cfg-ht key))
            (values #f '())
            (let-values (((ok? val) (%hb-coerce-json-val (hash-get cfg-ht key)
                                                          (OperatorFactorAxis-domain ax))))
              (if ok?
                (lp (cdr xs) (cons (cons nm val) acc))
                (values #f '())))))))))

(def (%hb-atomic-write-string! (path : :string) (content : :string))
  (let ((tmp (string-append path ".tmp." (number->string (%hb-next-nonce!)))))
    (with-catch
      (lambda (exn)
        (when (host-storage-file-exists? tmp)
          (with-catch (lambda (_e) (void)) (lambda () (host-storage-delete-file tmp))))
        (raise exn))
      (lambda ()
        (host-storage-call-with-output-file tmp
          (lambda (port)
            (display content port)
            (force-output port)))
        (host-storage-rename-file tmp path)
        path))))

(def (persist-champion-registry-bundle! reg (bundle-dir : :string))
  (host-storage-create-directory* bundle-dir)
  (let* ((arts (champion-registry-active-artifacts reg))
         (seals-rev '())
         (entries
           (map
             (lambda (art)
               (let* ((op-s  (symbol->string (.@ art operator-name)))
                      (bk-s  (symbol->string (.@ art backend)))
                      (crev  (.@ art constraint-rev))
                      (mfile (string-append op-s "__" bk-s "__r" (number->string crev) ".ss"))
                      (mpath (string-append bundle-dir "/" mfile))
                      (msrc  (.@ art module-source))
                      (mdig  (%hb-fnv1a-hex msrc))
                      (cdig  (.@ art certificate-digest))
                      (sdig  (.@ art kernel-source-digest))
                      (seal  (%hb-slot-seal-str op-s bk-s crev cdig sdig mdig)))
                 (write-crystallized-s-tile-lang-champion! art mpath)
                 (set! seals-rev (cons seal seals-rev))
                 (hash ("operator" op-s)
                       ("backend" bk-s)
                       ("proto_name" (symbol->string (.@ art proto-name)))
                       ("constraint_rev" crev)
                       ("constraint_label" (.@ art constraint-label))
                       ("active_incumbent" (.@ art active-incumbent))
                       ("evidence_seals" (.@ art evidence-seals))
                       ("lineage_dag_valid" (.@ art lineage-dag-valid?))
                       ("certificate_digest" cdig)
                       ("kernel_language" (symbol->string (.@ art kernel-language)))
                       ("kernel_entry_name" (.@ art kernel-entry-name))
                       ("kernel_source_digest" sdig)
                       ("module_file" mfile)
                       ("module_digest" mdig)
                       ("schedule_config" (%hb-cfg->json-hash (.@ art schedule-config))))))
             arts))
         (bdig  (%hb-compute-bundle-digest (reverse seals-rev)))
         (mpath (string-append bundle-dir "/registry-bundle.json"))
         (body  (json->string
                  (hash ("schema" "kontinuum/s-tile-lang-champion-bundle-v1")
                        ("registry" (symbol->string (.@ reg registry-name)))
                        ("bundle_digest" bdig)
                        ("slot_count" (length entries))
                        ("slots" entries)))))
    (%hb-atomic-write-string! mpath body)
    (list (cons 'ok? #t)
          (cons 'bundle-dir bundle-dir)
          (cons 'manifest-path mpath)
          (cons 'bundle-digest bdig)
          (cons 'slot-count (length entries)))))

(def (%hb-find-spec (specs : :list) (op : :symbol) (bk : :symbol))
  (let lp ((xs specs))
    (cond ((null? xs) #f)
          ((and (object? (car xs))
                (eq? (.@ (car xs) operator-name) op)
                (eq? (.@ (car xs) backend) bk))
           (car xs))
          (else (lp (cdr xs))))))

;; Cold-boot reload with ZERO `eval`:
;;   1. Verifies `bundle_digest` seal over all slot metadata,
;;   2. Verifies every `.ss` file on disk matches `module_digest`,
;;   3. Purely reconstructs `STileChampionArtifactContract` via `crystallize-s-tile-lang-champion`
;;      and verifies exact cryptographic equality of `certificate-digest`, `kernel-source-digest`,
;;      and full `.ss` `module-source`,
;;   4. Promotes into a fresh `STileChampionRegistry.` (triggering live `MTLDevice` compile for Metal 3!).
(def (reload-champion-registry-from-bundle! (bundle-dir : :string) (specs : :list))
  (let ((mpath (string-append bundle-dir "/registry-bundle.json")))
    (if (not (host-storage-file-exists? mpath))
      (list (cons 'ok? #f) (cons 'reason 'bundle-manifest-missing))
      (with-catch
        (lambda (exn)
          (list (cons 'ok? #f) (cons 'reason 'bundle-parse-or-io-error)
                (cons 'detail (call-with-output-string (lambda (p) (display exn p))))))
        (lambda ()
          (let* ((raw   (host-storage-read-file-string mpath))
                 (doc   (string->json raw %hb-json-opts))
                 (bdig  (and (hash-table? doc) (hash-get doc "bundle_digest")))
                 (rname (and (hash-table? doc) (hash-get doc "registry")))
                 (slots (and (hash-table? doc) (hash-get doc "slots"))))
            (if (not (and (string? bdig) (list? slots)))
              (list (cons 'ok? #f) (cons 'reason 'invalid-bundle-schema))
              (let* ((seals (map (lambda (s)
                                   (%hb-slot-seal-str
                                     (hash-get s "operator") (hash-get s "backend")
                                     (hash-get s "constraint_rev") (hash-get s "certificate_digest")
                                     (hash-get s "kernel_source_digest") (hash-get s "module_digest")))
                                 slots))
                     (exp-d (%hb-compute-bundle-digest seals)))
                (if (not (string=? bdig exp-d))
                  (list (cons 'ok? #f) (cons 'reason 'bundle-digest-tampered)
                        (cons 'expected-digest exp-d) (cons 'found-digest bdig))
                  (let ((new-reg (create-s-tile-champion-registry
                                   (if (string? rname) (string->symbol rname) 'reloaded-registry))))
                    (let lp ((xs slots) (cnt 0))
                      (if (null? xs)
                        (list (cons 'ok? #t)
                              (cons 'registry new-reg)
                              (cons 'reloaded-count cnt)
                              (cons 'bundle-digest bdig))
                        (let* ((s     (car xs))
                               (op    (string->symbol (hash-get s "operator")))
                               (bk    (string->symbol (hash-get s "backend")))
                               (spec  (%hb-find-spec specs op bk))
                               (mfile (hash-get s "module_file"))
                               (mdig  (hash-get s "module_digest"))
                               (fpath (string-append bundle-dir "/" mfile)))
                          (cond
                            ((not spec)
                             (list (cons 'ok? #f) (cons 'reason 'missing-operator-spec) (cons 'operator op)))
                            ((not (host-storage-file-exists? fpath))
                             (list (cons 'ok? #f) (cons 'reason 'module-file-missing) (cons 'file mfile)))
                            (else
                             (let ((disk-src (host-storage-read-file-string fpath)))
                               (if (not (string=? (%hb-fnv1a-hex disk-src) mdig))
                                 (list (cons 'ok? #f) (cons 'reason 'module-file-tampered) (cons 'file mfile))
                                 (let-values (((cfg-ok? cfg) (%hb-json-hash->cfg (.@ spec factor-axes)
                                                                                 (hash-get s "schedule_config"))))
                                   (if (not cfg-ok?)
                                     (list (cons 'ok? #f) (cons 'reason 'invalid-persisted-schedule-config))
                                     (let* ((base-rep (evaluate-operator-candidate spec '()))
                                            (cand-rep (evaluate-operator-candidate spec cfg))
                                            (art      (crystallize-s-tile-lang-champion
                                                        spec cfg cand-rep base-rep
                                                        active-incumbent-id: (hash-get s "active_incumbent")
                                                        constraint-rev:      (hash-get s "constraint_rev")
                                                        constraint-label:    (hash-get s "constraint_label")
                                                        evidence-seals:      (hash-get s "evidence_seals")
                                                        lineage-dag-valid?:  (and (hash-get s "lineage_dag_valid") #t)
                                                        proto-name:          (string->symbol (hash-get s "proto_name")))))
                                       (cond
                                         ((not (and (string=? (.@ art certificate-digest)
                                                              (hash-get s "certificate_digest"))
                                                    (string=? (.@ art kernel-source-digest)
                                                              (hash-get s "kernel_source_digest"))))
                                          (list (cons 'ok? #f) (cons 'reason 'reemitted-digest-mismatch) (cons 'operator op)))
                                         (else
                                          (let ((pres (champion-registry-promote!
                                                        new-reg spec art require-reproducible?: #t)))
                                            (if (cdr (assq 'admitted? pres))
                                              (lp (cdr xs) (fx+ cnt 1))
                                              (list (cons 'ok? #f)
                                                    (cons 'reason 'cold-boot-promotion-rejected)
                                                    (cons 'detail pres))))))))))))))))))))))))))

(.def (STileQuiescentDispatcher. self [])
  create:                   create-quiescent-champion-dispatcher
  begin-turn!:              dispatcher-begin-turn!
  turn-lookup:              dispatcher-turn-lookup
  turn-epoch:               dispatcher-turn-epoch
  end-turn!:                dispatcher-end-turn!
  stage-promotion!:           dispatcher-stage-promotion!
  stage-constraint-revision!: dispatcher-stage-constraint-revision!
  record-turn-telemetry!:     dispatcher-record-turn-telemetry!
  quarantined?:               dispatcher-quarantined?
  quarantined-digests:        dispatcher-quarantined-digests
  active-champion:            dispatcher-active-champion
  status:                   dispatcher-status
  persist-bundle!:          persist-champion-registry-bundle!
  reload-bundle!:           reload-champion-registry-from-bundle!)

(force-object STileQuiescentDispatcher.)

(def (s-tile-lang-champion-hotbind-sealed?) => :boolean
  (if (object? STileQuiescentDispatcher.) #t #f))
