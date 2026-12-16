;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Profiles.Config
;;; Feature:   WorkloadPresets
;;;
;;; Composable POO Workload Presets (`WorkloadPresetBase.`,
;;; `InteractiveLowLatencyPreset.`, `DeepReasoningVerifiedPreset.`,
;;; `DenseHighThroughputPreset.`, `HostSymbioticQuietPreset.`, and
;;; `DefaultWorkloadPresetCatalog.`).
;;;
;;; Operators and agents express high-level scientific intent via native Gerbil
;;; POO inheritance (`(.def (MyPreset. @ [InteractiveLowLatencyPreset.]) ...)`)
;;; and project any preset cleanly into an atomic multi-domain bundle spanning
;;; `models`, `serving`, `concurrency`, and `headroom`.
;;; 100% pure Gerbil/Gambit Scheme, ZERO raw mutex locking, ZERO C/FFI.

(import :std/encoding/json
        (only-in :clan/poo/object .def .o .@ .ref .slot? .all-slots object? force-object))

(export
  +workload-preset-domain-keys+
  WorkloadPresetBase.
  InteractiveLowLatencyPreset.
  DeepReasoningVerifiedPreset.
  DenseHighThroughputPreset.
  HostSymbioticQuietPreset.
  EpistemicAnnihilationVerifiedPreset.
  DefaultWorkloadPresetCatalog.
  workload-preset-serving-envelope-valid?
  workload-preset-valid?
  assert-default-workload-presets-valid!
  list-workload-presets
  resolve-workload-preset
  workload-preset->summary-hash
  workload-preset->bundle-json)

(def +workload-preset-domain-keys+
  '("models" "serving" "concurrency" "headroom" "tile-catalog" "epistemic-annihilation"))

;; Open POO base prototype for scientific serving workload intent presets.
(.def (WorkloadPresetBase. @ [])
  preset-id:         'workload-preset-base
  title:             "Workload Preset Base"
  description:       "Base composable POO workload preset"
  models-patch:      #f
  serving-patch:     #f
  concurrency-patch:  #f
  headroom-patch:               #f
  tile-catalog-patch:           #f
  epistemic-annihilation-patch: #f)

;; 1. Low-latency interactive serving on sparse MoE with disabled thinking overhead.
(.def (InteractiveLowLatencyPreset. @ [WorkloadPresetBase.])
  preset-id:   'interactive-low-latency
  title:       "Interactive Low-Latency MoE"
  description: "Sparse MoE fast response with tight 800us VSync slice and disabled thinking budget"
  models-patch:
    (hash ("default-model-id"    "qwen4-35b-a3b-moe")
          ("active-profile-ids"  '("qwen4-35b-a3b-moe"))
          ("fallback-profile-id" "qwen4-35b-a3b-moe")
          ("routing-policy"      "profile-match"))
  serving-patch:
    (hash ("slice-us"            800)
          ("max-tree-width"      4)
          ("host-share-pct"   75)
          ("vsync-yield-us"      200)
          ("enable-thinking"     #f)
          ("thinking-max-tokens" 0)
          ("answer-max-tokens"   128))
  concurrency-patch:
    (hash ("kv-slice-slabs"          192)
          ("cont-vm-quanta-per-tick" 1)))

;; 2. Deep verified reasoning with expanded thinking budget and DFA fact projection.
(.def (DeepReasoningVerifiedPreset. @ [WorkloadPresetBase.])
  preset-id:   'deep-reasoning-verified
  title:       "Deep Reasoning Verified"
  description: "Certified DFA-constrained thinking budget (1024 think / 256 answer) on sparse MoE"
  models-patch:
    (hash ("default-model-id"    "qwen4-35b-a3b-moe")
          ("active-profile-ids"  '("qwen4-35b-a3b-moe"))
          ("fallback-profile-id" "qwen4-35b-a3b-moe")
          ("routing-policy"      "profile-match"))
  serving-patch:
    (hash ("slice-us"             1200)
          ("max-tree-width"       8)
          ("host-share-pct"    80)
          ("vsync-yield-us"       200)
          ("enable-thinking"      #t)
          ("thinking-max-tokens"  1024)
          ("answer-max-tokens"    256)
          ("fact-projection-mode" "dfa-constrained"))
  concurrency-patch:
    (hash ("kv-slice-slabs"          256)
          ("cont-vm-quanta-per-tick" 2)))

;; 3. Dense high-throughput serving calibrated within the 120Hz VSync dense envelope.
(.def (DenseHighThroughputPreset. @ [WorkloadPresetBase.])
  preset-id:   'dense-high-throughput
  title:       "Dense High-Throughput"
  description: "Dense 31B model calibrated strictly inside the dense VSync slice*tree compute envelope"
  models-patch:
    (hash ("default-model-id"    "gemma4-31b-dense")
          ("active-profile-ids"  '("gemma4-31b-dense"))
          ("fallback-profile-id" "gemma4-31b-dense")
          ("routing-policy"      "profile-match"))
  serving-patch:
    (hash ("slice-us"            900)
          ("max-tree-width"      4)
          ("host-share-pct"   85)
          ("vsync-yield-us"      250)
          ("enable-thinking"     #f)
          ("thinking-max-tokens" 0)
          ("answer-max-tokens"   192))
  concurrency-patch:
    (hash ("kv-slice-slabs"          256)
          ("cont-vm-quanta-per-tick" 1)))

;; 4. Ultra-quiet host-symbiotic coexistence preserving desktop 120Hz frame smoothness.
(.def (HostSymbioticQuietPreset. @ [WorkloadPresetBase.])
  preset-id:   'host-symbiotic-quiet
  title:       "Host-Symbiotic Quiet Desktop"
  description: "Low-impact background serving with 600us slice, 45% bandwidth cap, and 600us VSync yield"
  models-patch:
    (hash ("default-model-id"    "qwen4-35b-a3b-moe")
          ("active-profile-ids"  '("qwen4-35b-a3b-moe"))
          ("fallback-profile-id" "qwen4-35b-a3b-moe")
          ("routing-policy"      "profile-match"))
  serving-patch:
    (hash ("slice-us"            600)
          ("max-tree-width"      4)
          ("host-share-pct"   45)
          ("vsync-yield-us"      600)
          ("enable-thinking"     #t)
          ("thinking-max-tokens" 256)
          ("answer-max-tokens"   128))
  concurrency-patch:
    (hash ("kv-slice-slabs"          128)
          ("cont-vm-quanta-per-tick" 1)))

;; 5. Formally-verified four-dimensional epistemic annihilation preset (`0-ULP` + MIMO + quotient + Trace-JIT).
(.def (EpistemicAnnihilationVerifiedPreset. @ [WorkloadPresetBase.])
  preset-id:   'epistemic-annihilation-verified
  title:       "Epistemic Annihilation Verified"
  description: "Activates directed-affine 0-ULP Super32 annihilation, persistent CPS FFN, post-EOS-frozen MIMO coalescing, idempotent canonical quotient, and k-anonymous Trace-JIT"
  models-patch:
    (hash ("default-model-id"    "qwen4-35b-a3b-moe")
          ("active-profile-ids"  '("qwen4-35b-a3b-moe"))
          ("fallback-profile-id" "qwen4-35b-a3b-moe")
          ("routing-policy"      "profile-match"))
  serving-patch:
    (hash ("slice-us"            1000)
          ("max-tree-width"      8)
          ("host-share-pct"      80)
          ("vsync-yield-us"      200)
          ("enable-thinking"     #t)
          ("thinking-max-tokens" 512)
          ("answer-max-tokens"   256))
  epistemic-annihilation-patch:
    (hash ("super32-enabled"                 #t)
          ("super32-base-cutoff-milli"       18020)
          ("cps-ffn-enabled"                 #t)
          ("mimo-enabled"                    #t)
          ("mimo-max-coalesced-streams"      16)
          ("mimo-freeze-eos-slots"           #t)
          ("quotient-policy"                 "whitespace-punct")
          ("quotient-kl-limit-milli"         40)
          ("trace-jit-enabled"               #t)
          ("trace-jit-anchor-window"         6)
          ("trace-jit-min-distinct-sessions" 3)
          ("trace-jit-max-entries"           512)
          ("trace-jit-max-candidates"        1024)
          ("require-zero-ulp-annihilation"   #t)
          ("require-idempotent-quotient"     #t)))

;; Extensible POO preset catalog (users inherit to add custom domain presets!).
(.def (DefaultWorkloadPresetCatalog. @ [])
  interactive-low-latency:         InteractiveLowLatencyPreset.
  deep-reasoning-verified:         DeepReasoningVerifiedPreset.
  dense-high-throughput:           DenseHighThroughputPreset.
  host-symbiotic-quiet:            HostSymbioticQuietPreset.
  epistemic-annihilation-verified: EpistemicAnnihilationVerifiedPreset.)

(def (%non-empty-string? x) => :boolean
  (and (string? x) (fx> (string-length x) 0)))

(def (workload-preset-serving-envelope-valid? sp) => :boolean
  (if (not (hash-table? sp))
    #f
    (let ((slice-us  (hash-get sp "slice-us"))
          (tree-w    (hash-get sp "max-tree-width"))
          (share-pct (hash-get sp "host-share-pct"))
          (yield-us  (hash-get sp "vsync-yield-us"))
          (think?    (hash-get sp "enable-thinking"))
          (think-tok (hash-get sp "thinking-max-tokens"))
          (ans-tok   (hash-get sp "answer-max-tokens")))
      (if (and (fixnum? slice-us) (fx> slice-us 0)
               (fixnum? tree-w) (fx> tree-w 0)
               (fixnum? share-pct) (fx>= share-pct 1) (fx<= share-pct 100)
               (or (not yield-us) (and (fixnum? yield-us) (fx>= yield-us 0)))
               (boolean? think?)
               (fixnum? think-tok) (fx>= think-tok 0)
               (or think? (fx= think-tok 0))
               (fixnum? ans-tok) (fx> ans-tok 0))
        #t #f))))

(def (workload-preset-valid? preset) => :boolean
  (if (not (and (object? preset)
                (.slot? preset 'preset-id)
                (.slot? preset 'title)
                (.slot? preset 'description)))
    #f
    (let ((pid  (.@ preset preset-id))
          (ttl  (.@ preset title))
          (desc (.@ preset description))
          (mp   (and (.slot? preset 'models-patch) (.@ preset models-patch)))
          (sp   (and (.slot? preset 'serving-patch) (.@ preset serving-patch)))
          (cp   (and (.slot? preset 'concurrency-patch) (.@ preset concurrency-patch)))
          (hp   (and (.slot? preset 'headroom-patch) (.@ preset headroom-patch)))
          (tp   (and (.slot? preset 'tile-catalog-patch) (.@ preset tile-catalog-patch)))
          (ep   (and (.slot? preset 'epistemic-annihilation-patch)
                     (.@ preset epistemic-annihilation-patch))))
      (if (and (symbol? pid)
               (fx> (string-length (symbol->string pid)) 0)
               (%non-empty-string? ttl)
               (%non-empty-string? desc)
               (or (not mp) (hash-table? mp))
               (or (not sp) (workload-preset-serving-envelope-valid? sp))
               (or (not cp) (hash-table? cp))
               (or (not hp) (hash-table? hp))
               (or (not tp) (hash-table? tp))
               (or (not ep) (hash-table? ep)))
        #t #f))))

(def (list-workload-presets (catalog DefaultWorkloadPresetCatalog.))
  (if (object? catalog) (.all-slots catalog) '()))

(def (resolve-workload-preset preset-id (catalog DefaultWorkloadPresetCatalog.))
  (let ((sym (cond
              ((and (symbol? preset-id) (fx> (string-length (symbol->string preset-id)) 0))
               preset-id)
              ((%non-empty-string? preset-id)
               (string->symbol preset-id))
              (else #f))))
    (if (and sym (object? catalog) (.slot? catalog sym))
      (let ((cand (.ref catalog sym)))
        (if (workload-preset-valid? cand) cand #f))
      #f)))

(def (%preset-domains-hash preset)
  (let ((dm (make-hash-table)))
    (let ((mp (and (.slot? preset 'models-patch) (.@ preset models-patch)))
          (sp (and (.slot? preset 'serving-patch) (.@ preset serving-patch)))
          (cp (and (.slot? preset 'concurrency-patch) (.@ preset concurrency-patch)))
          (hp (and (.slot? preset 'headroom-patch) (.@ preset headroom-patch)))
          (tp (and (.slot? preset 'tile-catalog-patch) (.@ preset tile-catalog-patch)))
          (ep (and (.slot? preset 'epistemic-annihilation-patch)
                   (.@ preset epistemic-annihilation-patch))))
      (when (hash-table? mp) (hash-put! dm "models" mp))
      (when (hash-table? sp) (hash-put! dm "serving" sp))
      (when (hash-table? cp) (hash-put! dm "concurrency" cp))
      (when (hash-table? hp) (hash-put! dm "headroom" hp))
      (when (hash-table? tp) (hash-put! dm "tile-catalog" tp))
      (when (hash-table? ep) (hash-put! dm "epistemic-annihilation" ep)))
    dm))

(def (workload-preset->summary-hash preset)
  (unless (workload-preset-valid? preset)
    (error "workload-preset->summary-hash: invalid workload preset object" preset))
  (let ((dm (%preset-domains-hash preset)))
    (hash ("preset_id" (symbol->string (.@ preset preset-id)))
          ("title" (.@ preset title))
          ("description" (.@ preset description))
          ("target_domains" (hash-keys dm))
          ("domains" dm))))

(def (workload-preset->bundle-json preset expected-digest: (expected-digest #f))
  (unless (workload-preset-valid? preset)
    (error "workload-preset->bundle-json: invalid workload preset object" preset))
  (unless (or (not expected-digest) (%non-empty-string? expected-digest))
    (error "workload-preset->bundle-json: expected-digest must be #f or non-empty string" expected-digest))
  (let ((root (hash ("domains" (%preset-domains-hash preset)))))
    (when expected-digest
      (hash-put! root "expected_digest" expected-digest))
    (json->string root)))

(def (assert-default-workload-presets-valid!) => :boolean
  (let ((pids (list-workload-presets DefaultWorkloadPresetCatalog.)))
    (unless (fx= (length pids) 5)
      (error "assert-default-workload-presets-valid!: expected 5 built-in presets" pids))
    (for-each
      (lambda (pid)
        (let ((p (resolve-workload-preset pid DefaultWorkloadPresetCatalog.)))
          (unless (and p (eq? (.@ p preset-id) pid) (hash-table? (.@ p serving-patch)))
            (error "assert-default-workload-presets-valid!: invalid built-in preset" pid))))
      pids)
    #t))

;; Eagerly materialize all built-in POO workload preset prototypes and verify
;; envelope invariants at module load time so concurrent readers never race.
(for-each force-object
  (list WorkloadPresetBase.
        InteractiveLowLatencyPreset.
        DeepReasoningVerifiedPreset.
        DenseHighThroughputPreset.
        HostSymbioticQuietPreset.
        EpistemicAnnihilationVerifiedPreset.
        DefaultWorkloadPresetCatalog.))
(assert-default-workload-presets-valid!)
