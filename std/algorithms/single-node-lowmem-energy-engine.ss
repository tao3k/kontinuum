;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Node Low-RAM & Energy-Optimal Composable POO Engine (Engine #20,
;;; `std/algorithms/single-node-lowmem-energy-engine.ss`, Ceilings XVI-XVIII
;;; + Defects M4 & M5, Wave-27 ADR-0217).
;;;
;;; Structurally decomposed via `:clan/poo` `.mix` prototype composition over
;;; 3 orthogonal sealed POO pillars + 1 unified immortal Still-Slab store:
;;;   1. `KeylessFoldingPillar.`    (`lowmem-keyless-folding.ss`,   Ceiling XVI)
;;;   2. `AsymmetricSiliconPillar.` (`lowmem-asymmetric-silicon.ss`, Ceiling XVII + M4)
;;;   3. `PingPongStreamPillar.`    (`lowmem-pingpong-stream.ss`,    Ceiling XVIII + M5)
;;;   4. `lowmem-energy-store`      (`lowmem-energy-store.ss`,       128B Audit + Seqlock)
;;; Plus 3 Live Epistemic Bridges (MCDE, ESJS, SRT),
;;; `Std.Codec` staged RFC-8259 JSON, `Std.Protocols` CLOS-MOP 3-arg fast cache,
;;; native `:std/interface` `EpistemicStage`, and `Std.Telemetry` collector.

(declare (not safe) (block))

(import :std/interface
        :std/sync/atomic
        (only-in :std/encoding/json string->json JSONReadOptions)
        (only-in :std/encoding/utf8 utf8-decode)
        (only-in :std/list/walist walist)
        (only-in :clan/poo/object .o .mix .def .cc .@ object?)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type
                 define-type Type. Record Function. Symbol String Bool
                 List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/codec/types
        :tao3k/kontinuum/std/codec/objects
        :tao3k/kontinuum/std/telemetry/objects
        "lowmem-keyless-folding.ss"
        "lowmem-asymmetric-silicon.ss"
        "lowmem-pingpong-stream.ss"
        "lowmem-energy-store.ss"
        "margin-certified-depth-exit.ss"
        "epistemic-silicon-synthesis.ss"
        "semantic-residual-transport.ss")

(export
  (import: "./lowmem-keyless-folding.ss")
  (import: "./lowmem-asymmetric-silicon.ss")
  (import: "./lowmem-pingpong-stream.ss")
  (import: "./lowmem-energy-store.ss")
  ;; 3 Live Epistemic Cross-Engine Bridges (MCDE, ESJS, SRT)
  lowmem-stream-with-mcde-exit! lowmem-route-and-fuse-tile! lowmem-fold-and-pack-residual!
  ;; Std.Codec Staged RFC-8259 JSON Wire Codec
  LowmemStepPacketContract make-lowmem-step-packet
  lowmem-step-wireProto. lowmem-step-wire-plan lowmem-step-wire-wire-codec
  lowmem-step-wire-encode-into! lowmem-step-wire-encode-u8
  encode-lowmem-step-into! encode-lowmem-step-u8 decode-lowmem-step-u8
  ;; Std.Protocols CLOS-MOP, Native EpistemicStage, & Std.Telemetry
  lowmem-dispatch-policy make-lowmem-policy-cache
  (struct-out lowmem-energy-stage) make-lowmem-stage
  LowmemTelemetryCollector. make-lowmem-telemetry-collector
  ;; Sealed Composed POO Types & Engine Prototype
  LowmemEnergyStoreType LowmemEnergyAlistType
  LowmemEnergyEngineContract derive-lowmem-energy-engine SingleNodeLowmemEnergyEngine.)

;; 1. Live Epistemic Cross-Engine Bridges (MCDE, ESJS, SRT)
(def (lowmem-stream-with-mcde-exit! (st : lowmem-energy-store) (mcde : mcde-store)
                                    (layer : :fixnum) (z1 : :fixnum) (z2 : :fixnum)
                                    (check-us : :fixnum) (slice-us : :fixnum)
                                    (layer-kib : :fixnum) (prefetch-us : :fixnum)
                                    (compute-us : :fixnum))
  (let ((probe (mcde-probe-layer-fast mcde layer z1 z2 check-us slice-us)))
    (if (fx= probe +MCDE-STATUS-CERTIFIED-EXIT+)
      (let-values (((ok? _stat saved-l saved-b)
                    (mcde-certify-and-record! mcde layer z1 z2 check-us slice-us)))
        (values ok? 'mcde-halted-zero-swap-stream saved-l saved-b))
      (let* ((ws-slot (lowmem-stream-write-slot-fast st))
             (ws-gen  (lowmem-stream-write-gen-fast st))
             (rc (lowmem-admit-step-fast! st 64 #f #f 0 500 50 2
                                          64 0 1 128 ws-slot ws-gen
                                          layer-kib prefetch-us compute-us)))
        (if (fx< rc 0)
          (values #f 'rejected-lowmem-stream-fence 0 0)
          (values #t 'streamed-next-layer-fenced (lowmem-stream-layer-fast st)
                  (pingpong-fused-dequant-spill-bytes #t (fx* layer-kib 1024))))))))

(def (lowmem-route-and-fuse-tile! (st : lowmem-energy-store) (esjs : esjs-store)
                                  (kernel-slot : :fixnum) (k-ops : :fixnum)
                                  (cube-rb : :fixnum) (vec-wb : :fixnum)
                                  (ub-kib : :fixnum) (tile-buf : :s64vector))
  (let* ((island (lowmem-route-island-fast st k-ops))
         (pwr    (silicon-island-power-mw (lowmem-energy-store-island-slab st) island)))
    (if (not (and (ub-pingpong-stage-admit? cube-rb vec-wb pwr ub-kib)
                  (fx<= pwr (lowmem-thermal-cap-fast st))))
      (begin
        (atomic-fxbox-fetch-add! (lowmem-energy-store-m4-rej-box st) 1)
        (values #f 'rejected-m4-ub-or-tdp island 0))
      (let ((rlen (esjs-execute-tile-fast! esjs kernel-slot tile-buf)))
        (if (fx< rlen 0)
          (values #f 'rejected-esjs-kernel island 0)
          (values #t 'fused-energy-optimal-tile island rlen))))))

(def (lowmem-fold-and-pack-residual! (st : lowmem-energy-store) (srt : srt-store)
                                     (tokens-added : :fixnum) (promote? : :boolean)
                                     (pin? : :boolean) (anchor-hash : :fixnum)
                                     (top1-margin : :fixnum) (quant-err : :fixnum)
                                     (lut-bits : :fixnum) (raw-in : :t) (res-in : :t)
                                     (proof-bits : :fixnum := +SRT-DEFAULT-PROOF-BITS+)
                                     (lane-res-bits : :fixnum := +SRT-DEFAULT-LANE-RES-BITS+)
                                     (raw-bits : :fixnum := +SRT-DEFAULT-RAW-BITS+)
                                     (energy-pj : :fixnum := +SRT-DEFAULT-ENERGY-PJ+))
  (if (not (lut-quant-margin-safe? top1-margin quant-err lut-bits))
    (begin
      (atomic-fxbox-fetch-add! (lowmem-energy-store-lut-rej-box st) 1)
      (values #f 'rejected-unsafe-lut-margin 0))
    (let* ((ws-slot (lowmem-stream-write-slot-fast st))
           (ws-gen  (lowmem-stream-write-gen-fast st))
           (rc (lowmem-admit-step-fast! st tokens-added promote? pin? anchor-hash
                                        top1-margin quant-err lut-bits
                                        32 0 1 128 ws-slot ws-gen 65536 100 200)))
      (if (fx< rc 0)
        (values #f 'rejected-lowmem-fold-cap rc)
        (let ((stat (srt-admit-vector-frame! srt raw-in res-in
                                             proof-bits lane-res-bits raw-bits energy-pj)))
          (if (not (or (eq? stat 'admitted-entailed-zero-bit)
                       (eq? stat 'admitted-bijective-residual)))
            (values #f stat (lowmem-active-anchors-fast st))
            (values #t 'folded-and-residual-packed (lowmem-active-anchors-fast st))))))))

;; 2. `Std.Codec` Staged RFC-8259 JSON Wire Codec (`0` Raw JSON Strings, `0.00 B/op`)
(define-type LowmemStepPacketContract
  (.cc (Record epoch: [Integer] turns: [Integer] active-anchors: [Integer]
               ram-kib: [Integer] island: [Integer] stream-layer: [Integer]
               ws-kib: [Integer] total-uj: [Integer]
               verdict: [String] digest: [String])
       identity: 'std/lowmem-step-packet sealed: #t))

(def (make-lowmem-step-packet ep tr anc ram isl sl ws uj vd dg)
  (let ((pkt (.o epoch: ep turns: tr active-anchors: anc ram-kib: ram island: isl
                 stream-layer: sl ws-kib: ws total-uj: uj verdict: vd digest: dg)))
    (unless (element? LowmemStepPacketContract pkt)
      (error "invalid lowmem step packet" pkt))
    pkt))

(defstaged-json-codec lowmem-step-wire
  format: 'json
  slots: ((epoch :fx) (turns :fx) (active-anchors :fx) (ram-kib :fx)
          (island :fx) (stream-layer :fx) (ws-kib :fx) (total-uj :fx)
          (verdict :str) (digest :str))
  schema:
  (lambda (slot)
    (walist (list (cons "epoch" (slot 'epoch)) (cons "turns" (slot 'turns))
                  (cons "active_anchors" (slot 'active-anchors)) (cons "ram_kib" (slot 'ram-kib))
                  (cons "island" (slot 'island)) (cons "stream_layer" (slot 'stream-layer))
                  (cons "ws_kib" (slot 'ws-kib)) (cons "total_uj" (slot 'total-uj))
                  (cons "verdict" (slot 'verdict)) (cons "digest" (slot 'digest))))))

(def (encode-lowmem-step-into! dst off ep tr anc ram isl sl ws uj vd dg)
  (lowmem-step-wire-encode-into! dst off ep tr anc ram isl sl ws uj vd dg))
(def (encode-lowmem-step-u8 ep tr anc ram isl sl ws uj vd dg)
  (lowmem-step-wire-encode-u8 ep tr anc ram isl sl ws uj vd dg))

(def %lowmem-json-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (decode-lowmem-step-u8 (buf : :u8vector)
                            (start : :fixnum := 0) (end : :fixnum := (u8vector-length buf)))
  (let* ((sub (if (and (fx= start 0) (fx= end (u8vector-length buf)))
                buf (subu8vector buf start end)))
         (ht  (string->json (utf8-decode sub) %lowmem-json-opts)))
    (make-lowmem-step-packet
      (hash-ref ht "epoch") (hash-ref ht "turns") (hash-ref ht "active_anchors")
      (hash-ref ht "ram_kib") (hash-ref ht "island") (hash-ref ht "stream_layer")
      (hash-ref ht "ws_kib") (hash-ref ht "total_uj")
      (hash-ref ht "verdict") (hash-ref ht "digest"))))

;; 3. `Std.Protocols` CLOS-MOP, Native `EpistemicStage`, & `Std.Telemetry`
(.defgeneric lowmem-dispatch-policy (regime island flags-mask))

(defmethod/tracked (lowmem-dispatch-policy (r (prototype ServingRegimeBase.)) island flags)
  (let ((m4?  (not (##fx= (##fxand flags +LOWMEM-FLAG-M4-SAFE+) 0)))
        (m5?  (not (##fx= (##fxand flags +LOWMEM-FLAG-M5-SAFE+) 0)))
        (lut? (not (##fx= (##fxand flags +LOWMEM-FLAG-LUT-SAFE+) 0))))
    (cond
      ((not lut?) 'reject-unsafe-lut)
      ((not m4?)  'reject-m4-ub-tdp)
      ((not m5?)  'reject-m5-swap-clobber)
      ((##fx= island 2) 'dispatch-cube-fenced)
      ((##fx= island 0) 'dispatch-host-cpu)
      (else 'dispatch-vector-simd))))

(defmethod/tracked (lowmem-dispatch-policy (r (prototype ColdNoveltyServingRegime.)) island flags)
  (let ((m4?  (not (##fx= (##fxand flags +LOWMEM-FLAG-M4-SAFE+) 0)))
        (m5?  (not (##fx= (##fxand flags +LOWMEM-FLAG-M5-SAFE+) 0)))
        (lut? (not (##fx= (##fxand flags +LOWMEM-FLAG-LUT-SAFE+) 0))))
    (cond
      ((not (and m4? m5? lut?)) 'reject-cold-lowmem-guard)
      ((##fx= island 2) 'dispatch-cold-cube-pingpong)
      (else 'dispatch-cold-vector-zero-swap))))

(defmethod/tracked (lowmem-dispatch-policy (r (prototype EpistemicServingRegime.)) island flags)
  (if (##fx= (##fxand flags 7) 7)
    (if (##fx= island 2) 'dispatch-slc-cube-fused 'dispatch-slc-vector-fused)
    'reject-slc-energy-envelope))

(def (make-lowmem-policy-cache)
  (clos-gen-cache-create
    'lowmem-dispatch-policy
    (lambda (_gf _epoch)
      (lambda (regime island flags)
        (let ((m4?  (not (##fx= (##fxand flags +LOWMEM-FLAG-M4-SAFE+) 0)))
              (m5?  (not (##fx= (##fxand flags +LOWMEM-FLAG-M5-SAFE+) 0)))
              (lut? (not (##fx= (##fxand flags +LOWMEM-FLAG-LUT-SAFE+) 0))))
          (cond
            ((eq? regime ColdNoveltyServingRegime.)
             (cond ((not (and m4? m5? lut?)) 'reject-cold-lowmem-guard)
                   ((##fx= island 2) 'dispatch-cold-cube-pingpong)
                   (else 'dispatch-cold-vector-zero-swap)))
            ((eq? regime EpistemicServingRegime.)
             (if (##fx= (##fxand flags 7) 7)
               (if (##fx= island 2) 'dispatch-slc-cube-fused 'dispatch-slc-vector-fused)
               'reject-slc-energy-envelope))
            ((not lut?) 'reject-unsafe-lut)
            ((not m4?)  'reject-m4-ub-tdp)
            ((not m5?)  'reject-m5-swap-clobber)
            ((##fx= island 2) 'dispatch-cube-fenced)
            ((##fx= island 0) 'dispatch-host-cpu)
            (else 'dispatch-vector-simd)))))))

(defstruct lowmem-energy-stage (name store sink admit-slot reject-slot) final: #t)

(def (make-lowmem-stage (st : lowmem-energy-store) (sink #f) (admit-slot 0) (reject-slot 1))
  (make-lowmem-energy-stage 'single-node-lowmem-energy-engine st sink admit-slot reject-slot))

(def (%lowmem-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx)))) (if p (cdr p) default)))

(defmethod {stage-name lowmem-energy-stage} (lambda (self) (lowmem-energy-stage-name self)))
(defmethod {stage-run lowmem-energy-stage}
  (lambda (self ctx)
    (let* ((st   (lowmem-energy-stage-store self))
           (sink (lowmem-energy-stage-sink self))
           (rc   (lowmem-admit-step-fast!
                   st (%lowmem-ctx-get ctx 'tokens-added 128)
                   (%lowmem-ctx-get ctx 'promote? #t)
                   (%lowmem-ctx-get ctx 'pin? #f)
                   (%lowmem-ctx-get ctx 'anchor-hash 7001)
                   (%lowmem-ctx-get ctx 'top1-margin 400)
                   (%lowmem-ctx-get ctx 'quant-err 40)
                   (%lowmem-ctx-get ctx 'lut-bits 2)
                   (%lowmem-ctx-get ctx 'k-ops 64)
                   (%lowmem-ctx-get ctx 'cube-rb 0)
                   (%lowmem-ctx-get ctx 'vec-wb 1)
                   (%lowmem-ctx-get ctx 'ub-kib 128)
                   (%lowmem-ctx-get ctx 'target-slot (lowmem-stream-write-slot-fast st))
                   (%lowmem-ctx-get ctx 'target-gen  (lowmem-stream-write-gen-fast st))
                   (%lowmem-ctx-get ctx 'layer-kib 65536)
                   (%lowmem-ctx-get ctx 'prefetch-us 120)
                   (%lowmem-ctx-get ctx 'compute-us 220)))
           (ok?  (fx>= rc 0)))
      (when sink
        (using (ts (TelemetrySinkIface sink) :- TelemetrySinkIface)
          (TelemetrySinkIface-record-slot!
            ts (if ok? (lowmem-energy-stage-admit-slot self)
                       (lowmem-energy-stage-reject-slot self)) 1)))
      `((ok? . ,ok?) (island-or-code . ,rc)
        (admitted-steps . ,(lowmem-steps-admitted-fast st))
        (rejected-total . ,(lowmem-rejected-total-fast st))
        (stream-layer . ,(lowmem-stream-layer-fast st)) . ,ctx))))

(def LowmemTelemetryCollector.
  (.mix (.o collector-id: 'single-node-lowmem-energy-engine store: #f) TelemetryCollectorBase.))

(.defmethod (telemetry-collect (c (prototype LowmemTelemetryCollector.)))
  (qualifier policy-append)
  (let ((st (.@ c store)))
    (if (lowmem-energy-store? st)
      (let ((ad  (lowmem-steps-admitted-fast st))
            (m4  (lowmem-m4-blocks-fast st))
            (m5  (lowmem-m5-blocks-fast st))
            (tdp (lowmem-tdp-blocks-fast st))
            (uj  (lowmem-total-energy-uj-fast st)))
        (list (make-metric-entry 'lowmem.admitted-steps ad ad ad ad)
              (make-metric-entry 'lowmem.m4-blocks m4 m4 m4 m4)
              (make-metric-entry 'lowmem.m5-blocks m5 m5 m5 m5)
              (make-metric-entry 'lowmem.tdp-blocks tdp tdp tdp tdp)
              (make-metric-entry 'lowmem.total-energy-uj uj uj uj uj)))
      '())))

(def (make-lowmem-telemetry-collector (in-store : lowmem-energy-store))
  (.o (:: @ LowmemTelemetryCollector.) store: in-store))

;; 4. Sealed Composed POO Contract & `.mix` Engine Prototype (Engine #20)
(define-type LowmemEnergyStoreType (.mix Type. (.o identity: 'std/lowmem-energy-store .element?: lowmem-energy-store?)))
(define-type LowmemEnergyAlistType (.mix Type. (.o identity: 'std/lowmem-energy-alist .element?: list?)))

(define-type LowmemEnergyEngineContract
  (.cc (.mix (Record feature-name: [(Exactly 'single-node-lowmem-energy-engine)]
                     implementation-name: [Symbol] complexity-class: [(Exactly 'O-const)]
                     zero-ffi?: [(Exactly #t)] zero-ulp-exact?: [(Exactly #t)]
                     describe: [(.cc Function. inputs: [] outputs: [LowmemEnergyAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
                     admissible?: [(.cc Function. inputs: [ProtocolContextType] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [List])]
                     diagnostics: [(.cc Function. inputs: [ProtocolContextType] outputs: [List])]
                     execute: [(.cc Function. inputs: [ProtocolContextType] outputs: [LifecycleResultType])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [List])]
                     create: [(.cc Function. inputs: []
                                   optional: [Integer Integer Integer Integer Integer]
                                   outputs: [LowmemEnergyStoreType])]
                     route-island: [(.cc Function. inputs: [LowmemEnergyStoreType Integer]
                                         optional: [Integer] outputs: [Integer])]
                     digest: [(.cc Function. inputs: [LowmemEnergyStoreType] outputs: [Integer])]
                     digest-hex: [(.cc Function. inputs: [LowmemEnergyStoreType] outputs: [String])]
                     safe?: [(.cc Function. inputs: [LowmemEnergyStoreType] outputs: [Bool])]
                     telemetry: [(.cc Function. inputs: [LowmemEnergyStoreType] outputs: [LowmemEnergyAlistType])])
             KeylessFoldingPillarSchema
             AsymmetricSiliconPillarSchema
             PingPongStreamPillarSchema
             EngineProtocolContract)
       identity: 'std/single-node-lowmem-energy-engine sealed: #t))

(def SingleNodeLowmemEnergyEngine.
  (.mix
    (.o feature-name: 'single-node-lowmem-energy-engine
        implementation-name: 'still-slab-poo-composed-ceilings-16-to-18-engine
        complexity-class: 'O-const zero-ffi?: #t zero-ulp-exact?: #t
        (create := lowmem-store-create) (route-island := lowmem-route-island-fast)
        (digest := lowmem-digest-fast) (digest-hex := lowmem-digest-hex)
        (safe? := lowmem-safe?) (telemetry := lowmem-telemetry))
    KeylessFoldingPillar.
    AsymmetricSiliconPillar.
    PingPongStreamPillar.
    AlgorithmEngineBase.))

(def (derive-lowmem-energy-engine overlay)
  (let ((derived (.mix overlay SingleNodeLowmemEnergyEngine.)))
    (unless (element? LowmemEnergyEngineContract derived)
      (error "derived single-node-lowmem-energy engine violated sealed contract" derived))
    derived))

(defmethod/tracked (engine-contract-admissible? (eng (prototype SingleNodeLowmemEnergyEngine.)) ctx)
  (qualifier contract-and)
  (and (ub-pingpong-stage-admit? (%lowmem-ctx-get ctx 'cube-rb 0)
                                 (%lowmem-ctx-get ctx 'vec-wb 1)
                                 (%lowmem-ctx-get ctx 'power-mw 12000)
                                 (%lowmem-ctx-get ctx 'ub-kib 128))
       (lut-quant-margin-safe? (%lowmem-ctx-get ctx 'top1-margin 400)
                               (%lowmem-ctx-get ctx 'quant-err 40)
                               (%lowmem-ctx-get ctx 'lut-bits 2))))

(defmethod/tracked (engine-capabilities (eng (prototype SingleNodeLowmemEnergyEngine.)))
  (qualifier policy-append)
  '(poo-mixin-composed-ceilings-16-to-18-pillars
    immortal-still-slab-keyless-o1-folding-and-32-anchor-bank
    wait-free-joules-per-vca-asymmetric-island-router-and-m4-ub-fence
    generation-fenced-zero-swap-pingpong-streaming-and-m5-clobber-firewall
    mcde-early-exit-esjs-tile-fusion-and-srt-residual-live-bridges))

(defmethod/tracked (engine-specialize (eng (prototype SingleNodeLowmemEnergyEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . still-slab-poo-composed-lowmem-energy)
    (ram-cap-kib . 2097152) (tdp-cap-mw . 35000) (ram-floor-kib . 524288)))

(defmethod/tracked (engine-specialize (eng (prototype SingleNodeLowmemEnergyEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . cold-novelty-zero-swap-pingpong-lut-streaming)
    (ub-cap-kib . 256) (dram-spills . 0) (zero-alloc-hot-probe . #t)))
