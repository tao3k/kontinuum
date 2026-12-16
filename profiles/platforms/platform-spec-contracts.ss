;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared Plane-1 Platform `json-proto` Contracts & Record Lowering Helpers
;;; (`profiles/platforms/platform-spec-contracts.ss`, `ADR-0140`, `REQ-JPROTO-13`):
;;;   Single canonical definition of hardware, concurrency, dispatch-rule,
;;;   staged-kernel-spec, kernel-profile overlay, and semantic kernel-family
;;;   contracts shared across NVIDIA CUDA (`cuda-nvidia.ss`) and macOS Apple
;;;   Silicon (`macos-apple-silicon.ss`). Zero upward mount imports.

(import (only-in :clan/poo/object .ref object? force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/profile-records
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/profiles/inference/kernel-profile)

(export make-platform-hardware-contract
        PlatformDispatchRuleContract
        PlatformStagedSpecContract
        PlatformConcurrencyContract
        PlatformKernelOverlayContract
        PlatformKernelFamilyContract
        lower-hardware-desc
        lower-dispatch-rule
        lower-dispatch-rules
        lower-staged-spec
        lower-kernel-profile
        lower-concurrency-desc)

(def +platform-dispatch-ops+
  '(linear fused-swiglu fused-multi flash-gqa lineage-gqa deltanet-ssm conv1d-ssm ssm-ab-proj any))
(def +platform-dispatch-dtypes+
  '(q2t ptq1_0 q4_0 fp8_e4m3 mxfp4 f16 f32 any))
(def +platform-dispatch-regimes+
  '(fast audit any))
(def +platform-staged-dim-roles+
  '(hidden head n-heads))

(def (%require-pos-fx! who (v : :fixnum))
  (unless (fx> v 0) (error who "expected positive fixnum" v)))

(def (%require-nonneg-fx! who (v : :fixnum))
  (unless (fx>= v 0) (error who "expected non-negative fixnum" v)))

(def (make-platform-hardware-contract allowed-backends default-id default-backend
                                      default-silicon default-sram default-ram
                                      default-ssm-pool default-ssm-ring
                                      default-tier-disk default-workers)
  (unless (and (pair? allowed-backends)
               (let lp ((bs allowed-backends))
                 (or (null? bs) (and (symbol? (car bs)) (lp (cdr bs))))))
    (error "make-platform-hardware-contract: allowed-backends must be non-empty symbol list"))
  (unless (and (symbol? default-id) (symbol? default-backend) (symbol? default-silicon)
               (memq default-backend allowed-backends))
    (error "make-platform-hardware-contract: invalid default backend/id/silicon"
           default-id default-backend default-silicon))
  (%require-pos-fx! "make-platform-hardware-contract: default-sram" default-sram)
  (%require-pos-fx! "make-platform-hardware-contract: default-ram" default-ram)
  (%require-nonneg-fx! "make-platform-hardware-contract: default-ssm-pool" default-ssm-pool)
  (%require-nonneg-fx! "make-platform-hardware-contract: default-ssm-ring" default-ssm-ring)
  (when (fx> default-ssm-ring default-ssm-pool)
    (error "make-platform-hardware-contract: default-ssm-ring exceeds default-ssm-pool"
           default-ssm-ring default-ssm-pool))
  (%require-nonneg-fx! "make-platform-hardware-contract: default-tier-disk" default-tier-disk)
  (%require-pos-fx! "make-platform-hardware-contract: default-workers" default-workers)
  (ProtoRecord
    (list
      (list 'id               ProtoSymbol default-id)
      (list 'backend          (ProtoSymbolEnum allowed-backends) default-backend)
      (list 'silicon-target   ProtoSymbol default-silicon)
      (list 'max-sram-bytes   ProtoInteger default-sram)
      (list 'ram-mib          ProtoInteger default-ram)
      (list 'ssm-pool-mib     ProtoInteger default-ssm-pool)
      (list 'ssm-ring-max-mib ProtoInteger default-ssm-ring)
      (list 'tier-disk-mib    ProtoInteger default-tier-disk)
      (list 'host-workers      ProtoInteger default-workers))))

(def PlatformDispatchRuleContract
  (ProtoRecord
    (list
      (list 'op                (ProtoSymbolEnum '(linear fused-swiglu fused-multi flash-gqa lineage-gqa deltanet-ssm conv1d-ssm ssm-ab-proj any)) 'linear)
      (list 'dtype             (ProtoSymbolEnum '(q2t ptq1_0 q4_0 fp8_e4m3 mxfp4 f16 f32 any)) 'any)
      (list 'regime            (ProtoSymbolEnum '(fast audit any)) 'any)
      (list 'min-b             ProtoInteger 1)
      (list 'max-b             ProtoInteger 65536)
      (list 'min-n             ProtoInteger 1)
      (list 'max-n             ProtoInteger 1048576)
      (list 'sram-bytes        ProtoInteger 4096)
      (list 'audit-zero-ulp-ok ProtoBool    #f)
      (list 'kernel-slot-id    ProtoInteger 0)
      (list 'kernel-name       ProtoNonEmptyString "kernel"))))

(def PlatformStagedSpecContract
  (ProtoRecord
    (list
      (list 'op-key         ProtoSymbol  'rmsnorm-f32)
      (list 'dim-role       (ProtoSymbolEnum '(hidden head n-heads)) 'hidden)
      (list 'dim-align      ProtoInteger 4)
      (list 'min-dim        ProtoInteger 4)
      (list 'bm             ProtoInteger 8)
      (list 'promotable     ProtoBool    #f)
      (list 'audit-zero-ulp ProtoBool    #t))))

(def PlatformConcurrencyContract
  (ProtoRecord
    (list
      (list 'id                      ProtoSymbol  'default-fanout)
      (list 'pool-workers            ProtoInteger 8)
      (list 'pool-scratch-cap        ProtoInteger 128)
      (list 'min-batch-tokenize      ProtoInteger 4)
      (list 'min-batch-c4-compile    ProtoInteger 4)
      (list 'min-batch-cold-dfa      ProtoInteger 4)
      (list 'min-batch-warm-dfa      ProtoInteger 64)
      (list 'min-batch-sample        ProtoInteger 2)
      (list 'min-batch-spec-verify   ProtoInteger 2)
      (list 'kv-slice-slabs          ProtoInteger 128)
      (list 'io-prefetch-lanes       ProtoInteger 2)
      (list 'cont-vm-quanta-per-tick ProtoInteger 2))))

(def PlatformKernelOverlayContract
  (ProtoRecord
    (list
      (list 'profile-id             ProtoSymbol 'overlay-profile)
      (list 'mode                   (ProtoSymbolEnum '(extra replace)) 'extra)
      (list 'spec-groups            (ProtoList ProtoSymbol) '())
      (list 'state-kind             ProtoInteger -1)
      (list 'weight-dtype           (ProtoSymbolEnum '(q2t ptq1_0 q4_0 fp8_e4m3 mxfp4 f16 f32 any)) 'any)
      (list 'require-audit-zero-ulp ProtoBool #f))))

(def PlatformKernelFamilyContract
  (ProtoRecord
    (list
      (list 'family-id      ProtoSymbol  'abstract-kernel-family)
      (list 'tile-m         ProtoInteger 32)
      (list 'tile-n         ProtoInteger 32)
      (list 'tile-k         ProtoInteger 32)
      (list 'max-batch      ProtoInteger 1024)
      (list 'sram-bytes     ProtoInteger 0)
      (list 'sram-cap-bytes ProtoInteger 16384)
      (list 'tdp-qos-tier   (ProtoSymbolEnum '(efficiency-background balanced performance-foreground))
            'efficiency-background))))

(def (lower-dispatch-rule r)
  (unless (object? r)
    (error "lower-dispatch-rule: expected POO dispatch-rule object"))
  (let ((op     (.ref r 'op))
        (dtype  (.ref r 'dtype))
        (regime (.ref r 'regime))
        (min-b  (.ref r 'min-b))
        (max-b  (.ref r 'max-b))
        (min-n  (.ref r 'min-n))
        (max-n  (.ref r 'max-n))
        (sram   (.ref r 'sram-bytes))
        (aud0   (.ref r 'audit-zero-ulp-ok))
        (slot   (.ref r 'kernel-slot-id))
        (kname  (.ref r 'kernel-name)))
    (unless (and (symbol? op) (memq op +platform-dispatch-ops+))
      (error "lower-dispatch-rule: invalid op" op))
    (unless (and (symbol? dtype) (memq dtype +platform-dispatch-dtypes+))
      (error "lower-dispatch-rule: invalid dtype" dtype))
    (unless (and (symbol? regime) (memq regime +platform-dispatch-regimes+))
      (error "lower-dispatch-rule: invalid regime" regime))
    (unless (and (fixnum? min-b) (fixnum? max-b) (fx> min-b 0) (fx<= min-b max-b))
      (error "lower-dispatch-rule: invalid batch range" min-b max-b))
    (unless (and (fixnum? min-n) (fixnum? max-n) (fx> min-n 0) (fx<= min-n max-n))
      (error "lower-dispatch-rule: invalid output dim range" min-n max-n))
    (unless (and (fixnum? sram) (fx>= sram 0))
      (error "lower-dispatch-rule: negative sram-bytes" sram))
    (unless (boolean? aud0)
      (error "lower-dispatch-rule: audit-zero-ulp-ok must be boolean" aud0))
    (when (and (eq? regime 'audit) (not aud0))
      (error "lower-dispatch-rule: audit regime requires audit-zero-ulp-ok=#t" kname))
    (unless (and (fixnum? slot) (fx>= slot 0))
      (error "lower-dispatch-rule: negative kernel-slot-id" slot))
    (unless (and (string? kname) (fx> (string-length kname) 0))
      (error "lower-dispatch-rule: empty kernel-name" kname))
    (make-kernel-dispatch-rule
      op dtype regime min-b max-b min-n max-n sram aud0 slot kname)))

(def (lower-dispatch-rules prof)
  (unless (object? prof)
    (error "lower-dispatch-rules: expected POO profile object"))
  (let ((raw-rules (.ref prof 'dispatch-rules)))
    (unless (list? raw-rules)
      (error "lower-dispatch-rules: dispatch-rules must be a list"))
    (let ((rules (map lower-dispatch-rule raw-rules)))
      (if (.ref prof 'append-genesis-rule)
        (append rules (list +genesis-0ulp-kernel-rule+))
        rules))))

(def (lower-hardware-desc hw)
  (unless (object? hw)
    (error "lower-hardware-desc: expected POO hardware object"))
  (let ((id       (.ref hw 'id))
        (backend  (.ref hw 'backend))
        (silicon  (.ref hw 'silicon-target))
        (sram     (.ref hw 'max-sram-bytes))
        (ram      (.ref hw 'ram-mib))
        (ssm-pool (.ref hw 'ssm-pool-mib))
        (ssm-ring (.ref hw 'ssm-ring-max-mib))
        (disk     (.ref hw 'tier-disk-mib))
        (workers  (.ref hw 'host-workers)))
    (unless (and (symbol? id) (symbol? backend) (symbol? silicon))
      (error "lower-hardware-desc: id/backend/silicon-target must be symbols"))
    (unless (and (fixnum? sram) (fx> sram 0))
      (error "lower-hardware-desc: max-sram-bytes must be positive" sram))
    (unless (and (fixnum? ram) (fx> ram 0))
      (error "lower-hardware-desc: ram-mib must be positive" ram))
    (unless (and (fixnum? ssm-pool) (fx>= ssm-pool 0)
                 (fixnum? ssm-ring) (fx>= ssm-ring 0)
                 (fx<= ssm-ring ssm-pool))
      (error "lower-hardware-desc: invalid ssm ring/pool budget" ssm-ring ssm-pool))
    (unless (and (fixnum? disk) (fx>= disk 0))
      (error "lower-hardware-desc: negative tier-disk-mib" disk))
    (unless (and (fixnum? workers) (fx> workers 0))
      (error "lower-hardware-desc: host-workers must be positive" workers))
    (make-hardware-profile-desc
      id backend silicon sram ram ssm-pool ssm-ring disk workers)))

(def (lower-staged-spec s)
  (unless (object? s)
    (error "lower-staged-spec: expected POO staged-spec object"))
  (let ((op-key (.ref s 'op-key))
        (role   (.ref s 'dim-role))
        (align  (.ref s 'dim-align))
        (mdim   (.ref s 'min-dim))
        (bm     (.ref s 'bm))
        (prom   (.ref s 'promotable))
        (aud0   (.ref s 'audit-zero-ulp)))
    (unless (symbol? op-key)
      (error "lower-staged-spec: op-key must be symbol" op-key))
    (unless (and (symbol? role) (memq role +platform-staged-dim-roles+))
      (error "lower-staged-spec: invalid dim-role" role))
    (unless (and (fixnum? align) (fx> align 0)
                 (fixnum? mdim) (fx> mdim 0)
                 (fx= (fxremainder mdim align) 0))
      (error "lower-staged-spec: min-dim must be a positive multiple of dim-align" mdim align))
    (unless (and (fixnum? bm) (fx> bm 0))
      (error "lower-staged-spec: bm must be positive" bm))
    (unless (and (boolean? prom) (boolean? aud0))
      (error "lower-staged-spec: promotable and audit-zero-ulp must be booleans"))
    (make-staged-kernel-spec op-key role align mdim bm prom aud0)))

(def (lower-kernel-profile prof rules specs (id-slot 'profile-id))
  (unless (and (object? prof) (symbol? id-slot))
    (error "lower-kernel-profile: expected POO profile object and symbol id-slot"))
  (let ((pid      (.ref prof id-slot))
        (backend  (.ref prof 'backend))
        (silicon  (.ref prof 'silicon-target))
        (skind    (.ref prof 'state-kind))
        (wdtype   (.ref prof 'weight-dtype))
        (req-aud0 (.ref prof 'require-audit-zero-ulp))
        (max-sram (.ref prof 'max-sram-bytes)))
    (unless (and (symbol? pid) (symbol? backend) (symbol? silicon) (symbol? wdtype))
      (error "lower-kernel-profile: profile symbols invalid"))
    (unless (and (fixnum? skind) (fx>= skind -1))
      (error "lower-kernel-profile: state-kind must be >= -1" skind))
    (unless (boolean? req-aud0)
      (error "lower-kernel-profile: require-audit-zero-ulp must be boolean"))
    (unless (and (fixnum? max-sram) (fx> max-sram 0))
      (error "lower-kernel-profile: max-sram-bytes must be positive" max-sram))
    (unless (and (list? rules)
                 (let lp ((rs rules))
                   (or (null? rs)
                       (and (kernel-dispatch-rule? (car rs))
                            (fx<= (kernel-dispatch-rule-sram-bytes (car rs)) max-sram)
                            (lp (cdr rs))))))
      (error "lower-kernel-profile: invalid rules or rule exceeds max-sram-bytes" max-sram))
    (unless (and (list? specs)
                 (let lp ((ss specs))
                   (or (null? ss)
                       (and (staged-kernel-spec? (car ss)) (lp (cdr ss))))))
      (error "lower-kernel-profile: specs must be list of staged-kernel-spec"))
    (make-kernel-profile-desc
      pid backend silicon skind wdtype rules specs req-aud0 max-sram)))

(def (lower-concurrency-desc cc)
  (unless (object? cc)
    (error "lower-concurrency-desc: expected POO concurrency object"))
  (let ((id       (.ref cc 'id))
        (workers  (.ref cc 'pool-workers))
        (scratch  (.ref cc 'pool-scratch-cap))
        (mb-tok   (.ref cc 'min-batch-tokenize))
        (mb-c4    (.ref cc 'min-batch-c4-compile))
        (mb-cold  (.ref cc 'min-batch-cold-dfa))
        (mb-warm  (.ref cc 'min-batch-warm-dfa))
        (mb-samp  (.ref cc 'min-batch-sample))
        (mb-spec  (.ref cc 'min-batch-spec-verify))
        (kv-slabs (.ref cc 'kv-slice-slabs))
        (io-lanes (.ref cc 'io-prefetch-lanes))
        (quanta   (.ref cc 'cont-vm-quanta-per-tick)))
    (unless (symbol? id)
      (error "lower-concurrency-desc: id must be symbol" id))
    (for-each
      (lambda (v)
        (unless (and (fixnum? v) (fx> v 0))
          (error "lower-concurrency-desc: concurrency parameter must be positive fixnum" v)))
      (list workers scratch mb-tok mb-c4 mb-cold mb-warm mb-samp mb-spec kv-slabs io-lanes quanta))
    (when (fx> mb-cold mb-warm)
      (error "lower-concurrency-desc: min-batch-cold-dfa exceeds min-batch-warm-dfa"
             mb-cold mb-warm))
    (make-concurrency-profile-desc
      id workers scratch mb-tok mb-c4 mb-cold mb-warm mb-samp mb-spec kv-slabs io-lanes quanta)))

;; Eagerly materialize module-level contracts for race-free concurrent reads.
(for-each force-object
          (list PlatformDispatchRuleContract
                PlatformStagedSpecContract
                PlatformConcurrencyContract
                PlatformKernelOverlayContract
                PlatformKernelFamilyContract))
