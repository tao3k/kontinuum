;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/kv-hit-lattice/structural-kv-policy
;;;
;;; Pure Lean-Verified Algebraic Policy for Kontinuum's Unified 5-Mode
;;; Structural KV Trigger Cascade, Native `:clan/poo` C4 Org Object-Layer
;;; Checkpointing, and Six-Law OOPP Uniform Geometry Coexistence.
;;;
;;; Mirrors `dev/proofs/lean/Runtime/UnifiedStructuralKvTriggerSafety.lean`
;;; 1-to-1 (Theorems 1..7: cascade precedence & non-regression, zero cross-tenant
;;; / cross-anchor leak, hybrid GDN non-commutative fail-closed `[RED-NEG 72]`,
;;; SWA arbitrary-offset vs origin-aligned EMKV2 bounds `[RED-NEG 96]`,
;;; DReD `O(blast_radius)` partial invalidation, Six-Law OOPP uniform geometry
;;; `SL-3/SL-4`, and C4 POO object-layer paragraph-edit prefix invariance).
;;;
;;; Strictly Layer-Pure `Runtime.InferenceContext`: ZERO GPU/wavefront imports,
;;; ZERO mutable state, ZERO C/FFI, ZERO `Any`.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object))

(export
  +structural-kv-default-uniform-oopp-cap+
  +structural-kv-plain-chat-uniform-cap+
  +structural-kv-max-gpu-slab-bytes+
  +structural-kv-max-host-anchor-bytes+
  +structural-kv-min-anchor-tokens+
  +org-c4-max-checkpoints-per-doc+
  structural-kv-adaptive-host-anchor-cap-bytes
  structural-kv-select-cascade-mode
  structural-kv-admit-section-hit?
  structural-kv-mount-geometry-admissible?
  structural-kv-live-oopp-compaction-admitted?
  structural-kv-uniform-oopp-guard?
  structural-kv-turn-uniform-oopp-guard?
  StructuralKvTriggerPolicy.)

(def +structural-kv-default-uniform-oopp-cap+ 8192)
(def +structural-kv-plain-chat-uniform-cap+   1024)
(def +structural-kv-max-gpu-slab-bytes+       (* 192 1024 1024)) ;; 192 MiB bounded GPU section slab pool
(def +structural-kv-max-host-anchor-bytes+    (* 640 1024 1024)) ;; 640 MiB bounded Host-RAM EMKV2 canonical-prefix pool (0 B persistent GPU VRAM; fits 2 full 26B SWA checkpoints)
(def +structural-kv-min-anchor-tokens+        32)
(def +org-c4-max-checkpoints-per-doc+         4)

;; Pure adaptive Host-RAM EMKV2 anchor pool ceiling (0 B persistent GPU VRAM):
;;   - `pressure >= 2` (critical): fail closed strictly to `0` (zero OOM risk).
;;   - `pressure == 1` (warn): preserve up to `min(320 MiB, avail / 7)` (1 full 26B SWA
;;     canonical-prefix checkpoint, <10% of free RAM) when `avail-ram-mib >= 1536`,
;;     tightening to `<= 64 MiB` below `1536 MiB`.
;;   - `pressure == 0` (nominal): `min(static-cap, max(64 MiB, avail-ram-mib / 8))`.
(def (structural-kv-adaptive-host-anchor-cap-bytes
       (avail-ram-mib : :fixnum)
       (pressure-lvl : :fixnum := 0)
       (static-cap-bytes : :integer := +structural-kv-max-host-anchor-bytes+)) => :integer
  (cond
    ((fx>= pressure-lvl 2) 0)
    ((fx<= avail-ram-mib 0) (min static-cap-bytes (* 256 1024 1024)))
    ((fx>= pressure-lvl 1)
     (let ((warn-mib (if (fx>= avail-ram-mib 1536)
                       (min 320 (quotient avail-ram-mib 7))
                       (min 64 (max 32 (quotient avail-ram-mib 24))))))
       (min static-cap-bytes (* warn-mib 1024 1024))))
    (else
     (let ((nom-mib (max 64 (quotient avail-ram-mib 8))))
       (min static-cap-bytes (* nom-mib 1024 1024))))))

;; Theorem 1: Unified 5-Mode Trigger Cascade (`Mode 0 -> Mode 1A/2/3 -> EMKV2 -> Cold`).
;; Returns `(values chosen-mode saved-toks)`.
(def (structural-kv-select-cascade-mode
       (live-lcp : :fixnum)
       (struct-saved : :fixnum)
       (slab-saved : :fixnum)
       (struct-admissible? : :boolean)
       (slab-admissible? : :boolean)
       (struct-mode : :symbol))
  (let ((eff-struct (if struct-admissible? struct-saved 0))
        (eff-slab   (if slab-admissible? slab-saved 0)))
    (cond
      ((and (fx> live-lcp 0) (fx>= live-lcp eff-struct) (fx>= live-lcp eff-slab))
       (values 'mode-0-prefix live-lcp))
      ((and (fx> eff-struct live-lcp) (fx>= eff-struct eff-slab))
       (values struct-mode eff-struct))
      ((fx> eff-slab live-lcp)
       (values 'emkv2-slab eff-slab))
      ((fx> live-lcp 0)
       (values 'mode-0-prefix live-lcp))
      (else
       (values 'cold-prefill 0)))))

;; Theorems 2 & 3 (`[RED-NEG 72]`): Tenant/Anchor isolation & GDN non-commutative fail-closed.
(def (structural-kv-admit-section-hit?
       (track : :symbol)
       (slab-tenant : :fixnum) (req-tenant : :fixnum)
       (slab-anchor : :string) (req-anchor : :string)
       (slab-content : :string) (req-content : :string)
       (dred-invalidated? : :boolean)
       (has-gdn? : :boolean)
       (reordered? : :boolean)) => :boolean
  (and (fx= slab-tenant req-tenant)
       (string=? slab-anchor req-anchor)
       (string=? slab-content req-content)
       (not dred-invalidated?)
       (not (and (eq? track 'strict-bit-zero-ulp) has-gdn? reordered?))))

;; Theorem 4 (`[RED-NEG 96]`): Arbitrary-offset section mounts vs origin-aligned EMKV2 bounds.
(def (structural-kv-mount-geometry-admissible?
       (dst-pos : :fixnum) (tok-len : :fixnum) (total-mounted : :fixnum)
       (kv-cap : :fixnum) (swa-win : :fixnum)) => :boolean
  (and (fx> tok-len 0)
       (fx>= dst-pos 0)
       (fx<= (fx+ dst-pos tok-len) total-mounted)
       (fx<= total-mounted kv-cap)
       (if (fx= dst-pos 0)
         #t
         (or (fx<= swa-win 0) (fx<= total-mounted swa-win)))))

;; Theorem 6 (`SL-3 / SL-4`): Six-Law OOPP compaction gate & uniform-geometry guard.
(def (structural-kv-live-oopp-compaction-admitted?
       (oopp-enabled? : :boolean)
       (track : :symbol)
       (capturing-reusable-slab? : :boolean)
       (n-pids : :fixnum)
       (uniform-reuse-cap : :fixnum := +structural-kv-default-uniform-oopp-cap+)) => :boolean
  (and oopp-enabled?
       (eq? track 'measure-conserving-splice)
       (not capturing-reusable-slab?)
       (fx> n-pids uniform-reuse-cap)))

;; Pure predicate returning `#t` when prefill MUST enforce uniform per-layer KV geometry.
(def (structural-kv-uniform-oopp-guard?
       (oopp-enabled? : :boolean)
       (track : :symbol)
       (n-pids : :fixnum)
       (uniform-reuse-cap : :fixnum := +structural-kv-default-uniform-oopp-cap+)) => :boolean
  (not (structural-kv-live-oopp-compaction-admitted?
         oopp-enabled? track #f n-pids uniform-reuse-cap)))

;; Pillar 8A (`Pillar8PlainChatOoppAuxCliffAndHorizonLaw.lean` Section 1):
;; Separates structural Org turns (`has-structural-org? = #t`, preserving 100% of
;; Theorem 6 uniform KV geometry up to `org-uniform-cap = 8192`) from plain non-Org
;; chat turns (`has-structural-org? = #f`, keeping short/medium multi-turn chats
;; `<= plain-uniform-cap = 1024` uniform for instant Mode-0 prefix reuse while
;; unlocking native Star-Causal OOPP on long plain prompts `> 1024`).
(def (structural-kv-turn-uniform-oopp-guard?
       (has-structural-org? : :boolean)
       (oopp-enabled? : :boolean)
       (track : :symbol)
       (n-pids : :fixnum)
       (org-uniform-cap : :fixnum := +structural-kv-default-uniform-oopp-cap+)
       (plain-uniform-cap : :fixnum := +structural-kv-plain-chat-uniform-cap+)) => :boolean
  (if has-structural-org?
    (structural-kv-uniform-oopp-guard? oopp-enabled? track n-pids org-uniform-cap)
    (or (not oopp-enabled?)
        (fx<= n-pids plain-uniform-cap))))

(.def StructuralKvTriggerPolicy.
  feature-name:                'inference-context/kv-hit-lattice/structural-kv-policy
  uniform-oopp-reuse-cap:      +structural-kv-default-uniform-oopp-cap+
  plain-chat-uniform-oopp-cap: +structural-kv-plain-chat-uniform-cap+
  max-gpu-slab-bytes:          +structural-kv-max-gpu-slab-bytes+
  max-host-anchor-bytes:       +structural-kv-max-host-anchor-bytes+
  min-anchor-tokens:           +structural-kv-min-anchor-tokens+
  max-c4-layer-checkpoints:    +org-c4-max-checkpoints-per-doc+
  .select-cascade-mode:        structural-kv-select-cascade-mode
  .admit-section-hit?:         structural-kv-admit-section-hit?
  .mount-geometry-admissible?: structural-kv-mount-geometry-admissible?
  .oopp-compaction-admitted?:  structural-kv-live-oopp-compaction-admitted?
  .uniform-oopp-guard?:        structural-kv-uniform-oopp-guard?
  .turn-uniform-oopp-guard?:   structural-kv-turn-uniform-oopp-guard?)

(force-object StructuralKvTriggerPolicy.)
