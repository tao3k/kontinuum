;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0074: Hardware-Blind & Model-Blind Headroom Overclocking Policy Engine
;;; (`profiles/inference/headroom-overclock.ss`).
;;;
;;; Built directly on Gerbil's native C4-linearized prototype object system:
;;;   - ZERO hardcoded machine specs (no M2/M4/CUDA constants).
;;;   - ZERO hardcoded model names (no Gemma/Qwen/DeepSeek/Llama constants).
;;;   - Concrete hardware profiles (`HardwareProfile.`) and model profiles
;;;     (`ModelProfile.`) extend `HeadroomOverclockEngine.` dynamically via
;;;     prototype inheritance (`@`) or `.mix` / `.derive` and bind at runtime
;;;     via `derive-headroom-overclock-desc`.

(import (only-in :clan/poo/object .def .@ .call .has? .mix object<-alist))

(export headroom-overclock-desc
        make-headroom-overclock-desc
        headroom-overclock-desc?
        headroom-overclock-desc-id
        headroom-overclock-desc-usable-mib
        headroom-overclock-desc-floor-mib
        headroom-overclock-desc-headroom-mib
        headroom-overclock-desc-hot-experts-mib
        headroom-overclock-desc-amx-pretrans-mib
        headroom-overclock-desc-spec-tree-mib
        headroom-overclock-desc-cow-prefix-mib
        headroom-overclock-desc-lookahead-ring-mib
        headroom-overclock-desc-cooldown-epochs
        headroom-overclock-desc-rolling-cold-layers
        validate-headroom-overclock-desc!
        HeadroomOverclockEngine.
        MoeHeadroomOverclockPolicy.
        DenseRollingFloorPolicy.
        derive-headroom-overclock-desc)

(defstruct headroom-overclock-desc
  ((id                  : :symbol)
   (usable-mib          : :fixnum)
   (floor-mib           : :fixnum)
   (headroom-mib        : :fixnum)
   (hot-experts-mib     : :fixnum)
   (amx-pretrans-mib    : :fixnum)
   (spec-tree-mib       : :fixnum)
   (cow-prefix-mib      : :fixnum)
   (lookahead-ring-mib  : :fixnum)
   (cooldown-epochs     : :fixnum)
   (rolling-cold-layers : :fixnum))
  final: #t)

(def (validate-headroom-overclock-desc! (d : headroom-overclock-desc)) => headroom-overclock-desc
  (using (x d :- headroom-overclock-desc)
    (let* ((usable x.usable-mib)
           (floor  x.floor-mib)
           (hdr    x.headroom-mib)
           (alloc  (+ x.hot-experts-mib x.amx-pretrans-mib x.spec-tree-mib
                      x.cow-prefix-mib x.lookahead-ring-mib)))
      (unless (and (> usable 0) (> floor 0) (<= floor usable)
                   (= hdr (- usable floor))
                   (>= x.hot-experts-mib 0)
                   (>= x.amx-pretrans-mib 0)
                   (>= x.spec-tree-mib 0)
                   (>= x.cow-prefix-mib 0)
                   (>= x.lookahead-ring-mib 0)
                   (<= alloc hdr)
                   (>= x.cooldown-epochs 1)
                   (>= x.rolling-cold-layers 0))
        (error "HeadroomOverclockEngine budget conservation violation"
               x.id usable floor alloc hdr))
      d)))

(def (%pct-share (total : :fixnum) (pct : :fixnum)) => :fixnum
  (if (or (<= total 0) (<= pct 0))
    0
    (quotient (* total pct) 100)))

(def (%allocate-overclock-desc policy (usable-mib : :fixnum) (floor-mib : :fixnum)
                               (rolling-override : :fixnum := -1))
  => headroom-overclock-desc
  (let* ((pid        (.@ policy profile-id))
         (hot-pct    (.@ policy hot-expert-pct))
         (amx-pct    (.@ policy amx-pretrans-pct))
         (spec-pct   (.@ policy spec-tree-pct))
         (pfx-pct    (.@ policy cow-prefix-pct))
         (la-pct     (.@ policy lookahead-ring-pct))
         (pct-sum    (+ hot-pct amx-pct spec-pct pfx-pct la-pct))
         (cooldown   (.@ policy cooldown-epochs))
         (rolling    (if (>= rolling-override 0)
                       rolling-override
                       (.@ policy rolling-cold-layers))))
    (unless (and (> usable-mib 0) (> floor-mib 0) (<= floor-mib usable-mib)
                 (>= hot-pct 0) (>= amx-pct 0) (>= spec-pct 0) (>= pfx-pct 0) (>= la-pct 0)
                 (<= pct-sum 100))
      (error "Invalid HeadroomOverclockEngine allocation parameters"
             pid usable-mib floor-mib pct-sum))
    (let* ((hdr      (- usable-mib floor-mib))
           (hot-mib  (%pct-share hdr hot-pct))
           (amx-mib  (%pct-share hdr amx-pct))
           (spec-mib (%pct-share hdr spec-pct))
           (pfx-mib  (%pct-share hdr pfx-pct))
           (la-mib   (%pct-share hdr la-pct)))
      (validate-headroom-overclock-desc!
        (make-headroom-overclock-desc
          pid usable-mib floor-mib hdr
          hot-mib amx-mib spec-mib pfx-mib la-mib
          cooldown rolling)))))

(def (%resolve-usable-mib policy hw-profile) => :fixnum
  (:-
    (cond
     ((and hw-profile (.has? hw-profile usable-ram-mib))
      (.@ hw-profile usable-ram-mib))
     ((and hw-profile (.has? hw-profile ram-mib))
      (let ((ram (:- (.@ hw-profile ram-mib) :fixnum))
            (pct (:- (.@ policy usable-ram-pct) :fixnum)))
        (%pct-share ram pct)))
     ((and (.has? policy usable-mib) (> (:- (.@ policy usable-mib) :fixnum) 0))
      (.@ policy usable-mib))
     (else
      (error "HeadroomOverclockEngine requires HardwareProfile with ram-mib or explicit usable-mib")))
    :fixnum))

(def (%resolve-floor-mib policy model-profile) => :fixnum
  (:-
    (cond
     ((and model-profile (.has? model-profile resident-floor-mib)
           (> (:- (.@ model-profile resident-floor-mib) :fixnum) 0))
      (.@ model-profile resident-floor-mib))
     ((and (.has? policy floor-mib) (> (:- (.@ policy floor-mib) :fixnum) 0))
      (.@ policy floor-mib))
     (else
      (error "HeadroomOverclockEngine requires ModelProfile with resident-floor-mib or explicit floor-mib")))
    :fixnum))

(def (%resolve-rolling-cold policy model-profile) => :fixnum
  (:-
    (cond
     ((and model-profile (.has? model-profile rolling-cold-layers))
      (.@ model-profile rolling-cold-layers))
     (else (.@ policy rolling-cold-layers)))
    :fixnum))

;; Abstract, 100% hardware-blind & model-blind Headroom Overclocking Engine prototype.
;; Inherit (`@ HeadroomOverclockEngine.`) or `.mix` / `.derive` dynamically per workload.
(.def (HeadroomOverclockEngine. self [])
  profile-id: 'headroom-overclock-engine
  usable-ram-pct: 88        ;; Default OS-safe usable fraction of any HardwareProfile `ram-mib`
  usable-mib: 0             ;; Dynamically derived from HardwareProfile unless overridden
  floor-mib: 0              ;; Dynamically derived from ModelProfile unless overridden
  ;; C4-ordered headroom share percentages (sum <= 100; integer floor guarantees conservation):
  hot-expert-pct: 25        ;; Dynamic C4-linearized hot MoE expert working set
  amx-pretrans-pct: 25      ;; C4 Tier-1 overclock: zero-unpack AMX pretrans tiles
  spec-tree-pct: 18         ;; C4 Tier-2 overclock: wide SpecFrontier verification tree
  cow-prefix-pct: 18        ;; C4 Tier-3 overclock: deep COW prefix KV & continuation pool
  lookahead-ring-pct: 14    ;; C4 Tier-4 overclock: Lane-B async router-lookahead prefetch ring
  cooldown-epochs: 4        ;; Anti-thrashing hysteresis window
  rolling-cold-layers: 0
  .derive: (lambda (patch-alist)
             (.mix (object<-alist patch-alist) self))
  .allocate: (lambda (usable-mib floor-mib)
               (%allocate-overclock-desc self usable-mib floor-mib))
  .bind: (lambda (hw-profile model-profile)
           (%allocate-overclock-desc
             self
             (%resolve-usable-mib self hw-profile)
             (%resolve-floor-mib self model-profile)
             (%resolve-rolling-cold self model-profile))))

;; Neutral model-blind MoE headroom ratio policy (balances hot experts + 4 C4 overclock lanes).
(.def (MoeHeadroomOverclockPolicy. @ HeadroomOverclockEngine.)
  profile-id: 'moe-headroom-overclock-policy
  hot-expert-pct: 26
  amx-pretrans-pct: 26
  spec-tree-pct: 18
  cow-prefix-pct: 17
  lookahead-ring-pct: 13
  cooldown-epochs: 4)

;; Neutral model-blind Dense rolling-strata floor policy (0 hot-expert MiB, shifts headroom to AMX/KV/Lookahead).
(.def (DenseRollingFloorPolicy. @ HeadroomOverclockEngine.)
  profile-id: 'dense-rolling-floor-policy
  hot-expert-pct: 0
  amx-pretrans-pct: 35
  spec-tree-pct: 18
  cow-prefix-pct: 25
  lookahead-ring-pct: 22
  cooldown-epochs: 6)

(def (derive-headroom-overclock-desc policy hw-profile model-profile) => headroom-overclock-desc
  (:- (.call policy .bind hw-profile model-profile) headroom-overclock-desc))
