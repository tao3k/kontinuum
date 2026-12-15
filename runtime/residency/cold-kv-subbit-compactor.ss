;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Cold-KV Sub-2-Bit / TurboQuant QJL Compactor & Cross-Plane Arbitrage Bridge
;;; (`runtime/residency/cold-kv-subbit-compactor.ss`, `REQ-DELC-36`).
;;;
;;; Connects `HadamardSubbitCodec` (1.58-bit ternary / 3.0-bit TurboQuant QJL)
;;; and `CrossPlaneMemoryArbitrator` (MiniCache depth folding + Split-Merkle VoI
;;; + strict two-phase KV<->Expert quota transfers) directly into the live
;;; serving memory-governor compaction loop for BOTH dense and MoE models:
;;;   1. Attention-Sink Protection: NEVER compresses any token
;;;      position `pos < sink-count` or explicit anchor slab (`subbit-kv-anchor-protected?`).
;;;   2. Pressure-Adaptive Sub-Bit Mode:
;;;      - Nominal/Soft (`pressure <= 1`): `pack-turboquant-qjl-slab` (3.0 bits/val,
;;;        unbiased inner product, 5.33x vs FP16; >10x stacked with MiniCache).
;;;      - Hard/Critical (`pressure >= 2`): `pack-hadamard-ternary-slab` (1.58-bit
;;;        ternary, 9.85x vs FP16).
;;;      Commits ONLY when `compressed_bytes < orig_fp16_bytes` (strict byte savings).
;;;   3. Fail-Closed Verified Rehydration: verifies `(epoch, seed)` match
;;;      AND `verify-hadamard-subbit-slab` header/checksum before computing
;;;      `turboquant-qjl-inner-product` or unpacking ternary weights.
;;;   4. Two-Phase Arbitrage Coupling: registers freed bytes
;;;      and drives `CrossPlaneMemoryArbitrator` with flat depth-1 lock discipline
;;;      (NEVER holds compactor mutex while calling `arb`!).
;;;
;;; Strictly pure Gerbil Scheme (`:clan/poo`, `:std/sync/mutex-guard`, SRFI-230),
;;; ZERO C/FFI, ZERO raw mutexes, `RUNTIME_IMPORTS_SERVER=0`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/vector/u8vector
        (only-in :clan/poo/object .o .mix .call)
        :tao3k/kontinuum/runtime/residency/hadamard-subbit-codec
        :tao3k/kontinuum/runtime/residency/cross-plane-memory-arbitrage)

(export ColdKvSubbitCompactorProto.
        make-cold-kv-subbit-compactor)

(defstruct cold-kv-compressed-entry
  ((slab-id    : :t)
   (token-pos  : :fixnum)
   (epoch      : :integer)
   (seed       : :fixnum)
   (mode       : :symbol)
   (dim        : :fixnum)
   (orig-bytes : :fixnum)
   (comp-bytes : :fixnum)
   (packed-u8  : :u8vector))
  final: #t)

(def (%f32-all-finite? (v : :f32vector)) => :boolean
  (let ((n (f32vector-length v)))
    (let lp ((i 0))
      (if (fx>= i n)
        #t
        (let ((x (f32vector-ref v i)))
          (if (or (nan? x) (infinite? x))
            #f
            (lp (fx+ i 1))))))))

(def (%f32-dot (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (fxmin (f32vector-length a) (f32vector-length b))))
    (let lp ((i 0) (acc 0.0))
      (if (fx>= i n)
        acc
        (lp (fx+ i 1) (fl+ acc (fl* (f32vector-ref a i) (f32vector-ref b i))))))))

(def ColdKvSubbitCompactorProto.
  (.o (:: @ [])
      engine-id: 'cold-kv-subbit-compactor
      sink-count: 4
      max-slabs: 4096))

(def (make-cold-kv-subbit-compactor
       arbitrator: (arb #f)
       sink-count: (default-sinks 4)
       max-slabs: (max-cap 4096))
  (let ((mu                 (make-completion-fifo-gate 'cold-kv-subbit-compactor))
        (closed-b           (make-atomic-fxbox 0))
        (arb-box            (make-atomic-box arb))
        (entries-ht         (make-hash-table))
        (sinks-eff          (fxmax 1 default-sinks))
        (cap-eff            (fxmax 16 max-cap))
        (orig-bytes-total-b (make-atomic-box 0))
        (comp-bytes-total-b (make-atomic-box 0))
        (freed-bytes-cum-b  (make-atomic-box 0))
        (sinks-protected-b  (make-atomic-fxbox 0))
        (tq-compressed-b    (make-atomic-fxbox 0))
        (tern-compressed-b  (make-atomic-fxbox 0))
        (rehydrate-ok-b     (make-atomic-fxbox 0))
        (stale-rejects-b    (make-atomic-fxbox 0))
        (arb-runs-b         (make-atomic-fxbox 0))
        (arb-freed-cum-b    (make-atomic-box 0)))
    (letrec
      ((closed?
         (lambda ()
           (fx= (atomic-fxbox-ref closed-b (memory-order acquire)) 1)))
       (current-arb
         (lambda ()
           (atomic-box-ref arb-box (memory-order acquire)))))
      (.mix
        (.o sink-count: sinks-eff
            max-slabs:  cap-eff
            .set-arbitrator!:
              (lambda (new-arb)
                (atomic-box-set! arb-box new-arb (memory-order release))
                (void))
            .arbitrator:
              (lambda () (current-arb))
            .close!:
              (lambda ()
                (when (fx= (atomic-fxbox-swap! closed-b 1 (memory-order acquire-release)) 0)
                  (with-completion-fifo-gate mu
                    (for-each (lambda (k) (hash-remove! entries-ht k)) (hash-keys entries-ht))
                    (atomic-box-set! orig-bytes-total-b 0)
                    (atomic-box-set! comp-bytes-total-b 0)))
                (atomic-box-set! arb-box #f (memory-order release))
                (void))
            ;; Compress one cold KV slab under attention-sink & power-of-two guards.
            .compress-cold-slab!:
              (lambda (slab-id vec-f32 token-pos epoch seed pressure-level
                       sink-count: (sc #f)
                       explicit-anchor?: (anchor? #f))
                (let ((eff-sinks (if (and (fixnum? sc) (fx>= sc 0)) sc sinks-eff)))
                  (cond
                    ((closed?)
                     (.o compressed?: #f reason: 'closed mode: 'none
                         orig-bytes: 0 comp-bytes: 0 freed-bytes: 0 ratio-bps: 10000))
                    ((or (not (f32vector? vec-f32))
                         (not (fixnum? token-pos))
                         (not (integer? epoch)) (< epoch 0)
                         (not (fixnum? seed))
                         (not (fixnum? pressure-level)))
                     (.o compressed?: #f reason: 'bad-args mode: 'none
                         orig-bytes: 0 comp-bytes: 0 freed-bytes: 0 ratio-bps: 10000))
                    ;; NEVER crush attention sinks (`pos < sink-count`) or explicit anchors!
                    ((subbit-kv-anchor-protected? token-pos eff-sinks anchor?)
                     (atomic-fxbox-fetch-add! sinks-protected-b 1 (memory-order relaxed))
                     (.o compressed?: #f reason: 'attention-sink-protected mode: 'fp16-anchor
                         orig-bytes: (* (f32vector-length vec-f32) 2)
                         comp-bytes: (* (f32vector-length vec-f32) 2)
                         freed-bytes: 0 ratio-bps: 10000))
                    ((or (not (power-of-two-dim? (f32vector-length vec-f32)))
                         (not (%f32-all-finite? vec-f32)))
                     (.o compressed?: #f reason: 'invalid-vector mode: 'none
                         orig-bytes: 0 comp-bytes: 0 freed-bytes: 0 ratio-bps: 10000))
                    (else
                     (let* ((dim    (f32vector-length vec-f32))
                            (orig-b (fx* dim 2)) ;; FP16 KV baseline = 2 bytes/elem
                            (use-t? (fx>= pressure-level 2))
                            (v-mode (if use-t? 'hadamard-ternary 'turboquant-qjl)))
                       (let-values (((packed _pst)
                                     (if use-t?
                                       (pack-hadamard-ternary-slab
                                         vec-f32 seed token-pos: token-pos
                                         sink-count: eff-sinks explicit-anchor?: anchor?)
                                       (pack-turboquant-qjl-slab
                                         vec-f32 seed token-pos: token-pos
                                         sink-count: eff-sinks explicit-anchor?: anchor?))))
                         (let* ((comp-b (if (u8vector? packed) (u8vector-length packed) orig-b))
                                (freed  (fxmax 0 (fx- orig-b comp-b))))
                           (if (or (not (u8vector? packed)) (fx>= comp-b orig-b))
                             (.o compressed?: #f reason: 'non-shrinking-pack mode: v-mode
                                 orig-bytes: orig-b comp-bytes: comp-b freed-bytes: 0 ratio-bps: 10000)
                             (let ((admitted?
                                    (with-completion-fifo-gate mu
                                      (cond
                                        ((closed?) #f)
                                        ((and (not (hash-key? entries-ht slab-id))
                                              (fx>= (hash-length entries-ht) cap-eff))
                                         #f)
                                        (else
                                         (let ((prev (hash-get entries-ht slab-id)))
                                           (when (cold-kv-compressed-entry? prev)
                                             (atomic-box-set! orig-bytes-total-b
                                               (max 0 (- (atomic-box-ref orig-bytes-total-b)
                                                         (cold-kv-compressed-entry-orig-bytes prev))))
                                             (atomic-box-set! comp-bytes-total-b
                                               (max 0 (- (atomic-box-ref comp-bytes-total-b)
                                                         (cold-kv-compressed-entry-comp-bytes prev))))))
                                         (hash-put! entries-ht slab-id
                                           (make-cold-kv-compressed-entry
                                             slab-id token-pos epoch seed v-mode dim orig-b comp-b packed))
                                         (atomic-box-set! orig-bytes-total-b (+ (atomic-box-ref orig-bytes-total-b) orig-b))
                                         (atomic-box-set! comp-bytes-total-b (+ (atomic-box-ref comp-bytes-total-b) comp-b))
                                         (atomic-box-set! freed-bytes-cum-b (+ (atomic-box-ref freed-bytes-cum-b) freed))
                                         #t)))))
                               (if (not admitted?)
                                 (.o compressed?: #f reason: 'slab-cap-full mode: v-mode
                                     orig-bytes: orig-b comp-bytes: comp-b freed-bytes: 0 ratio-bps: 10000)
                                 (begin
                                   (if use-t?
                                     (atomic-fxbox-fetch-add! tern-compressed-b 1 (memory-order relaxed))
                                     (atomic-fxbox-fetch-add! tq-compressed-b 1 (memory-order relaxed)))
                                   (.o compressed?: #t
                                       reason:      'compressed
                                       mode:        v-mode
                                       orig-bytes:  orig-b
                                       comp-bytes:  comp-b
                                       freed-bytes: freed
                                       ratio-bps:   (subbit-compression-ratio-bps dim comp-b)))))))))))))
            ;; Fail-closed rehydration / inner-product evaluation.
            ;; Rejects stale epochs, mismatched seeds, corrupt headers, or dimension mismatch!
            .rehydrate-inner-product:
              (lambda (slab-id q-f32 expected-epoch expected-seed)
                (let ((ent (with-completion-fifo-gate mu
                             (and (not (closed?)) (hash-get entries-ht slab-id)))))
                  (cond
                    ((not (cold-kv-compressed-entry? ent))
                     (atomic-fxbox-fetch-add! stale-rejects-b 1 (memory-order relaxed))
                     (.o ok?: #f reason: 'missing-slab score: 0.0 mode: 'none))
                    ((not (= (cold-kv-compressed-entry-epoch ent) expected-epoch))
                     (atomic-fxbox-fetch-add! stale-rejects-b 1 (memory-order relaxed))
                     (.o ok?: #f reason: 'epoch-mismatch score: 0.0 mode: (cold-kv-compressed-entry-mode ent)))
                    ((not (fx= (cold-kv-compressed-entry-seed ent) expected-seed))
                     (atomic-fxbox-fetch-add! stale-rejects-b 1 (memory-order relaxed))
                     (.o ok?: #f reason: 'seed-mismatch score: 0.0 mode: (cold-kv-compressed-entry-mode ent)))
                    ((or (not (f32vector? q-f32))
                         (not (fx= (f32vector-length q-f32) (cold-kv-compressed-entry-dim ent)))
                         (not (%f32-all-finite? q-f32)))
                     (atomic-fxbox-fetch-add! stale-rejects-b 1 (memory-order relaxed))
                     (.o ok?: #f reason: 'query-mismatch score: 0.0 mode: (cold-kv-compressed-entry-mode ent)))
                    (else
                     (let* ((u8   (cold-kv-compressed-entry-packed-u8 ent))
                            (md   (cold-kv-compressed-entry-mode ent))
                            (v-ok (verify-hadamard-subbit-slab
                                    u8 expected-seed: expected-seed
                                    expected-dim: (cold-kv-compressed-entry-dim ent))))
                       (if (not v-ok)
                         (begin
                           (atomic-fxbox-fetch-add! stale-rejects-b 1 (memory-order relaxed))
                           (.o ok?: #f reason: 'corrupt-slab-header score: 0.0 mode: md))
                         (let ((sc (if (eq? md 'turboquant-qjl)
                                     (let-values (((val _st) (turboquant-qjl-inner-product q-f32 u8 expected-seed)))
                                       val)
                                     (let-values (((k-rec _st) (unpack-hadamard-ternary-slab u8 expected-seed)))
                                       (and (f32vector? k-rec) (%f32-dot q-f32 k-rec))))))
                           (if (and (flonum? sc) (not (nan? sc)) (not (infinite? sc)))
                             (begin
                               (atomic-fxbox-fetch-add! rehydrate-ok-b 1 (memory-order relaxed))
                               (.o ok?: #t reason: 'ok score: sc mode: md))
                             (begin
                               (atomic-fxbox-fetch-add! stale-rejects-b 1 (memory-order relaxed))
                               (.o ok?: #f reason: 'decode-failed score: 0.0 mode: md))))))))))
            ;; Corrupt/tamper test helper or eviction path: remove a compressed slab cleanly.
            .evict-slab!:
              (lambda (slab-id)
                (with-completion-fifo-gate mu
                  (let ((prev (hash-get entries-ht slab-id)))
                    (if (cold-kv-compressed-entry? prev)
                      (begin
                        (hash-remove! entries-ht slab-id)
                        (atomic-box-set! orig-bytes-total-b
                          (max 0 (- (atomic-box-ref orig-bytes-total-b)
                                    (cold-kv-compressed-entry-orig-bytes prev))))
                        (atomic-box-set! comp-bytes-total-b
                          (max 0 (- (atomic-box-ref comp-bytes-total-b)
                                    (cold-kv-compressed-entry-comp-bytes prev))))
                        #t)
                      #f))))
            ;; Live cross-plane pressure arbitrage:
            ;; Invokes `CrossPlaneMemoryArbitrator` strictly OUTSIDE `mu` (flat depth-1 lock!).
            .run-pressure-arbitrage!:
              (lambda (req-bytes expert-voi-us-per-mib
                       fold-result: (fold-res #f)
                       hysteresis-us-per-mib: (hyst-us 500))
                (let ((a (current-arb)))
                  (if (or (closed?) (not a) (<= req-bytes 0))
                    (values 'noop 0)
                    (let-values (((st freed)
                                  (with-catch
                                    (lambda (_e) (values 'error 0))
                                    (lambda ()
                                      (.call a .arbitrage-kv-to-experts!
                                             req-bytes expert-voi-us-per-mib
                                             hysteresis-us-per-mib: hyst-us
                                             fold-result: fold-res)))))
                      (atomic-fxbox-fetch-add! arb-runs-b 1 (memory-order relaxed))
                      (when (and (integer? freed) (> freed 0))
                        (with-completion-fifo-gate mu
                          (atomic-box-set! arb-freed-cum-b (+ (atomic-box-ref arb-freed-cum-b) freed))))
                      (values st (if (integer? freed) freed 0))))))
            .snapshot:
              (lambda ()
                (let-values (((cnt ob cb fc af)
                              (with-completion-fifo-gate mu
                                (values (hash-length entries-ht)
                                        (atomic-box-ref orig-bytes-total-b)
                                        (atomic-box-ref comp-bytes-total-b)
                                        (atomic-box-ref freed-bytes-cum-b)
                                        (atomic-box-ref arb-freed-cum-b)))))
                  (hash ("closed"                (closed?))
                        ("sink_count"            sinks-eff)
                        ("slab_count"            cnt)
                        ("orig_bytes_resident"   ob)
                        ("comp_bytes_resident"   cb)
                        ("active_saved_bytes"    (max 0 (- ob cb)))
                        ("freed_bytes_total"     fc)
                        ("sinks_protected"       (atomic-fxbox-ref sinks-protected-b (memory-order acquire)))
                        ("turboquant_compressed" (atomic-fxbox-ref tq-compressed-b (memory-order acquire)))
                        ("ternary_compressed"    (atomic-fxbox-ref tern-compressed-b (memory-order acquire)))
                        ("rehydrate_ok"          (atomic-fxbox-ref rehydrate-ok-b (memory-order acquire)))
                        ("stale_rejects"         (atomic-fxbox-ref stale-rejects-b (memory-order acquire)))
                        ("arbitrage_runs"        (atomic-fxbox-ref arb-runs-b (memory-order acquire)))
                        ("arbitrage_freed_bytes" af)
                        ("arbitrator_bound"      (if (current-arb) #t #f))))))
        ColdKvSubbitCompactorProto.))))
