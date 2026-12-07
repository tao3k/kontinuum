;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; macOS Apple Silicon (M2 Pro / M3 / M4 Metal) Hardware & Kernel Profiles
;;; (`profiles/platforms/macos-apple-silicon.ss`, migrated to canonical Plane-1
;;; L1 `json-proto` prototypes in `ADR-0140`, `REQ-JPROTO-11`):
;;;   Canonical owner of all Apple Silicon Metal dispatch rules, hardware
;;;   profiles, reference concurrency profiles, semantic kernel families, and
;;;   pure immutable kernel profile overlays. Embedded at compile time from
;;;   four strictly zero-digit L1 JSON prototypes under `./specs/`:
;;;     - `./specs/apple-silicon-pro.json`
;;;     - `./specs/apple-silicon-max.json` (POO-inherits nested `hardware` + `concurrency`)
;;;     - `./specs/apple-silicon-dispatch.json` (`38` rules + genesis, `9` overlays, `19` families)
;;;     - `./specs/apple-silicon-staged-specs.json` (`9` tables / `101` staged specs)

(import (only-in :clan/poo/object .def .@ .cc .call .ref)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/kernel-profile
        :tao3k/kontinuum/profiles/platforms/platform-spec-contracts)

(export AppleHardwareContract
        AppleConcurrencyContract
        AppleHostProfileContract
        AppleDispatchBundleContract
        AppleStagedSpecsContract
        AppleSiliconProProfile.
        AppleSiliconMaxProfile.
        AppleDispatchBundleProfile.
        AppleStagedSpecsProfile.
        +apple8-m2pro-q2t-rules+
        KernelFamilySpec.
        +apple8-semantic-kernel-families+
        specialize-kernel-family
        +ref-hw-apple8-m2pro-32gb+
        +ref-hw-apple9-m4max-128gb+
        +ref-concurrency-27b-m2pro+
        +macos-apple-silicon-base-specs+
        +macos-apple-silicon-gqa-specs+
        +macos-apple-silicon-ptq1-raw-specs+
        +macos-apple-silicon-q2t-specs+
        +macos-apple-silicon-ssm-gqa-specs+
        +macos-apple-silicon-ptq1-amx-specs+
        +macos-apple-silicon-ptq1-s18-roofline-specs+
        +macos-apple-silicon-ptq1-x3-fast-specs+
        +macos-apple-silicon-vpt-amx-specs+
        +kernel-profile-apple8-base+
        +kernel-profile-apple8-gqa+
        +kernel-profile-apple8-hybrid-ssm+
        +kernel-profile-apple8-ptq1-raw+
        +kernel-profile-apple8-q2t+
        +kernel-profile-apple8-ssm-gqa+
        +kernel-profile-apple8-ptq1-amx+
        +kernel-profile-apple8-ptq1-s18-roofline+
        +kernel-profile-apple8-ptq1-x3-fast+
        +kernel-profile-apple8-vpt-amx+)

(def AppleHardwareContract
  (make-platform-hardware-contract
    '(apple-metal) 'apple8-m2pro-32gb 'apple-metal 'apple8-m2pro
    32768 32768 4096 512 8192 8))

(def AppleConcurrencyContract PlatformConcurrencyContract)

(def AppleHostProfileContract
  (ProtoRecord
    (list
      (list 'profile-id  ProtoSymbol 'apple8-m2pro-ref)
      (list 'extends     ProtoString "")
      (list 'hardware    AppleHardwareContract #f)
      (list 'concurrency AppleConcurrencyContract #f))))

(def AppleDispatchBundleContract
  (ProtoRecord
    (list
      (list 'base-profile-id          ProtoSymbol 'apple8-base)
      (list 'backend                  (ProtoSymbolEnum '(apple-metal)) 'apple-metal)
      (list 'silicon-target           ProtoSymbol 'apple8-m2pro)
      (list 'state-kind               ProtoInteger -1)
      (list 'weight-dtype             ProtoSymbol 'any)
      (list 'require-audit-zero-ulp   ProtoBool #f)
      (list 'max-sram-bytes           ProtoInteger 32768)
      (list 'append-genesis-rule      ProtoBool #t)
      (list 'dispatch-rules           (ProtoList PlatformDispatchRuleContract) '())
      (list 'profile-overlays         (ProtoList PlatformKernelOverlayContract) '())
      (list 'kernel-family-defaults   PlatformKernelFamilyContract #f)
      (list 'semantic-kernel-families (ProtoList PlatformKernelFamilyContract) '()))))

(def AppleStagedSpecsContract
  (ProtoRecord
    (list
      (list 'base         (ProtoList PlatformStagedSpecContract) '())
      (list 'gqa          (ProtoList PlatformStagedSpecContract) '())
      (list 'ptq-raw      (ProtoList PlatformStagedSpecContract) '())
      (list 'qtwo         (ProtoList PlatformStagedSpecContract) '())
      (list 'ssm-gqa      (ProtoList PlatformStagedSpecContract) '())
      (list 'ptq-amx      (ProtoList PlatformStagedSpecContract) '())
      (list 'ptq-roofline (ProtoList PlatformStagedSpecContract) '())
      (list 'ptq-fast     (ProtoList PlatformStagedSpecContract) '())
      (list 'vpt-amx      (ProtoList PlatformStagedSpecContract) '()))))

(.def AppleHostProfileBase.
  profile-id: 'apple8-m2pro-ref
  extends:    "")

(def AppleSiliconProJson
  (json-proto AppleHostProfileContract "./specs/apple-silicon-pro.json"))
(.def (AppleSiliconProProfile. @ [AppleSiliconProJson AppleHostProfileBase.]))

;; M4 Max POO-inherits `hardware.backend`, `hardware.max-sram-bytes`, and the
;; full `concurrency` record directly from `AppleSiliconProProfile.`.
(def AppleSiliconMaxJson
  (json-proto AppleHostProfileContract "./specs/apple-silicon-max.json"))
(.def (AppleSiliconMaxProfile. @ [AppleSiliconMaxJson AppleSiliconProProfile.]))

(def AppleDispatchBundleProfile.
  (json-proto AppleDispatchBundleContract "./specs/apple-silicon-dispatch.json"))

(def AppleStagedSpecsProfile.
  (json-proto AppleStagedSpecsContract "./specs/apple-silicon-staged-specs.json"))

(def +apple8-m2pro-q2t-rules+
  (lower-dispatch-rules AppleDispatchBundleProfile.))

(def +ref-hw-apple8-m2pro-32gb+
  (lower-hardware-desc (.ref AppleSiliconProProfile. 'hardware)))

(def +ref-hw-apple9-m4max-128gb+
  (lower-hardware-desc (.ref AppleSiliconMaxProfile. 'hardware)))

(def +ref-concurrency-27b-m2pro+
  (lower-concurrency-desc (.ref AppleSiliconProProfile. 'concurrency)))

(def (%lower-spec-group key)
  (map lower-staged-spec (.ref AppleStagedSpecsProfile. key)))

(def +macos-apple-silicon-base-specs+          (%lower-spec-group 'base))
(def +macos-apple-silicon-gqa-specs+           (%lower-spec-group 'gqa))
(def +macos-apple-silicon-ptq1-raw-specs+      (%lower-spec-group 'ptq-raw))
(def +macos-apple-silicon-q2t-specs+           (%lower-spec-group 'qtwo))
(def +macos-apple-silicon-ssm-gqa-specs+       (%lower-spec-group 'ssm-gqa))
(def +macos-apple-silicon-ptq1-amx-specs+      (%lower-spec-group 'ptq-amx))
(def +macos-apple-silicon-ptq1-s18-roofline-specs+ (%lower-spec-group 'ptq-roofline))
(def +macos-apple-silicon-ptq1-x3-fast-specs+  (%lower-spec-group 'ptq-fast))
(def +macos-apple-silicon-vpt-amx-specs+       (%lower-spec-group 'vpt-amx))

(def +apple-spec-group-alist+
  (list (cons 'base         +macos-apple-silicon-base-specs+)
        (cons 'gqa          +macos-apple-silicon-gqa-specs+)
        (cons 'ptq-raw      +macos-apple-silicon-ptq1-raw-specs+)
        (cons 'qtwo         +macos-apple-silicon-q2t-specs+)
        (cons 'ssm-gqa      +macos-apple-silicon-ssm-gqa-specs+)
        (cons 'ptq-amx      +macos-apple-silicon-ptq1-amx-specs+)
        (cons 'ptq-roofline +macos-apple-silicon-ptq1-s18-roofline-specs+)
        (cons 'ptq-fast     +macos-apple-silicon-ptq1-x3-fast-specs+)
        (cons 'vpt-amx      +macos-apple-silicon-vpt-amx-specs+)))

(def (%resolve-spec-groups keys)
  (let lp ((ks keys) (acc '()))
    (if (null? ks)
      acc
      (let ((hit (assq (car ks) +apple-spec-group-alist+)))
        (unless hit
          (error "Unknown Apple Silicon staged spec group" (car ks)))
        (lp (cdr ks) (append acc (cdr hit)))))))

(def +kernel-profile-apple8-base+
  (lower-kernel-profile
    AppleDispatchBundleProfile.
    +apple8-m2pro-q2t-rules+
    +macos-apple-silicon-base-specs+
    'base-profile-id))

(def (%build-overlay-profile target-id)
  (let lp ((ovs (.ref AppleDispatchBundleProfile. 'profile-overlays)))
    (cond
     ((null? ovs)
      (error "Missing Apple Silicon kernel profile overlay in JSON prototype" target-id))
     ((eq? (.ref (car ovs) 'profile-id) target-id)
      (let* ((ov    (car ovs))
             (specs (%resolve-spec-groups (.ref ov 'spec-groups)))
             (mode  (.ref ov 'mode))
             (sk    (.ref ov 'state-kind))
             (wd    (.ref ov 'weight-dtype))
             (aud?  (.ref ov 'require-audit-zero-ulp)))
        (if (eq? mode 'replace)
          (overlay-kernel-profile
            +kernel-profile-apple8-base+ target-id
            replace-specs: specs
            state-kind: sk
            weight-dtype: wd
            require-audit-0ulp?: aud?)
          (overlay-kernel-profile
            +kernel-profile-apple8-base+ target-id
            extra-specs: specs
            state-kind: sk
            weight-dtype: wd
            require-audit-0ulp?: aud?))))
     (else (lp (cdr ovs))))))

(def +kernel-profile-apple8-gqa+               (%build-overlay-profile 'apple8-gqa))
(def +kernel-profile-apple8-hybrid-ssm+        (%build-overlay-profile 'apple8-hybrid-ssm))
(def +kernel-profile-apple8-ptq1-raw+          (%build-overlay-profile 'apple8-ptq1-raw))
(def +kernel-profile-apple8-q2t+               (%build-overlay-profile 'apple8-q2t))
(def +kernel-profile-apple8-ssm-gqa+           (%build-overlay-profile 'apple8-ssm-gqa))
(def +kernel-profile-apple8-ptq1-amx+          (%build-overlay-profile 'apple8-ptq1-amx))
(def +kernel-profile-apple8-ptq1-s18-roofline+ (%build-overlay-profile 'apple8-ptq1-s18-roofline))
(def +kernel-profile-apple8-ptq1-x3-fast+      (%build-overlay-profile 'apple8-ptq1-x3-fast))
(def +kernel-profile-apple8-vpt-amx+           (%build-overlay-profile 'apple8-vpt-amx))

;; Semantic Parameterized POO Kernel-Family Registry (`REQ-EMMU-61`):
;; Base defaults decoded from `apple-silicon-dispatch.json` (`kernel-family-defaults`).
(def %apple-family-defaults
  (.ref AppleDispatchBundleProfile. 'kernel-family-defaults))

(.def (KernelFamilySpec. @ [%apple-family-defaults])
  .valid?:
    (lambda (spec)
      (and (> (.@ spec tile-m) 0) (> (.@ spec tile-n) 0) (> (.@ spec tile-k) 0)
           (<= (.@ spec sram-bytes) (.@ spec sram-cap-bytes))
           (>= (.@ spec max-batch) (.@ spec tile-m)))))

(def (specialize-kernel-family (base KernelFamilySpec.)
                               family-id: (fid #f)
                               tile-m: (tm #f) tile-n: (tn #f) tile-k: (tk #f)
                               max-batch: (mb #f) sram-bytes: (sb #f)
                               sram-cap-bytes: (sc #f) tdp-qos-tier: (qt #f))
  (let ((sp (.cc base
                 family-id: (or fid (.@ base family-id))
                 tile-m: (or tm (.@ base tile-m))
                 tile-n: (or tn (.@ base tile-n))
                 tile-k: (or tk (.@ base tile-k))
                 max-batch: (or mb (.@ base max-batch))
                 sram-bytes: (or sb (.@ base sram-bytes))
                 sram-cap-bytes: (or sc (.@ base sram-cap-bytes))
                 tdp-qos-tier: (or qt (.@ base tdp-qos-tier)))))
    (unless (.call KernelFamilySpec. .valid? sp)
      (error "Invalid KernelFamilySpec specialization" sp))
    sp))

(def +apple8-semantic-kernel-families+
  (map (lambda (f)
         (specialize-kernel-family KernelFamilySpec.
           family-id: (.ref f 'family-id)
           tile-m: (.ref f 'tile-m)
           tile-n: (.ref f 'tile-n)
           tile-k: (.ref f 'tile-k)
           max-batch: (.ref f 'max-batch)
           sram-bytes: (.ref f 'sram-bytes)
           sram-cap-bytes: (.ref f 'sram-cap-bytes)
           tdp-qos-tier: (.ref f 'tdp-qos-tier)))
       (.ref AppleDispatchBundleProfile. 'semantic-kernel-families)))
