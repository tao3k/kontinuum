;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/config/presets.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/config/presets)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def +preset-order+
  (vector 'interactive-low-latency
          'deep-reasoning-verified
          'dense-high-throughput
          'host-symbiotic-quiet
          'epistemic-annihilation-verified))

(.def (WorkloadPresetsEnvelopeSpec. @ ConformanceFunflowSpec.)
  target-name:          "workload-presets-poo-inheritance-and-envelope-safety"
  source-path:          "profiles/config/presets.ss"
  boundary-probe-id:    "workload-presets-poo-inheritance-and-envelope-safety:catalog-inheritance-serving-envelope-and-bundle-bounds"
  concurrency-probe-id: "workload-presets-poo-inheritance-and-envelope-safety:concurrent-8thread-preset-resolve-and-bundle-json-storm"
  attack-probe-id:      "workload-presets-poo-inheritance-and-envelope-safety:attack:bad-share-pct-zero-slice-or-disabled-thinking-budget-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((idx   (cf-jint (cf-jref st "presetIdx")))
           (sl    (cf-jint (cf-jref st "sliceUs")))
           (tw    (cf-jint (cf-jref st "treeWidth")))
           (hs    (cf-jint (cf-jref st "hostSharePct")))
           (te?   (cf-jbool (cf-jref st "thinkingEnabled")))
           (tt    (cf-jint (cf-jref st "thinkingMaxTokens")))
           (at    (cf-jint (cf-jref st "answerMaxTokens"))))
      (cf-assert-true! "replay-idx-range" (and (fx>= idx 0) (fx<= idx 4)))
      (let* ((pid (vector-ref +preset-order+ idx))
             (p   (resolve-workload-preset pid))
             (sp  (.@ p serving-patch)))
        (cf-assert-true! "replay-preset-valid" (workload-preset-valid? p))
        (cf-assert-eq! "replay-slice" (hash-get sp "slice-us") sl)
        (cf-assert-eq! "replay-tree-w" (hash-get sp "max-tree-width") tw)
        (cf-assert-eq! "replay-share" (hash-get sp "host-share-pct") hs)
        (cf-assert-eq! "replay-think-en" (hash-get sp "enable-thinking") te?)
        (cf-assert-eq! "replay-think-tok" (hash-get sp "thinking-max-tokens") tt)
        (cf-assert-eq! "replay-ans-tok" (hash-get sp "answer-max-tokens") at))))

  boundary-check!:
  (lambda ()
    ;; 1. Built-in catalog and hard gate
    (cf-assert-true! "assert-defaults-ok" (assert-default-workload-presets-valid!))
    (cf-assert-eq! "domain-keys-count" (length +workload-preset-domain-keys+) 6)
    (cf-assert-eq! "builtin-count" (length (list-workload-presets)) 5)
    (cf-assert-true! "non-obj-catalog-empty" (null? (list-workload-presets 'not-obj)))

    ;; 2. Resolution by symbol, string, invalid inputs, and custom catalog
    (cf-assert-true! "resolve-sym"
      (eq? (.@ (resolve-workload-preset 'interactive-low-latency) preset-id) 'interactive-low-latency))
    (cf-assert-true! "resolve-str"
      (eq? (.@ (resolve-workload-preset "epistemic-annihilation-verified") preset-id)
           'epistemic-annihilation-verified))
    (cf-assert-false! "resolve-empty-str" (resolve-workload-preset ""))
    (cf-assert-false! "resolve-empty-sym" (resolve-workload-preset (string->symbol "")))
    (cf-assert-false! "resolve-unknown" (resolve-workload-preset 'unknown-preset))
    (cf-assert-false! "resolve-non-str-sym" (resolve-workload-preset 123))
    (cf-assert-false! "resolve-bad-catalog" (resolve-workload-preset 'interactive-low-latency 'bad-cat))
    (let ((bad-cat (.o broken: 'not-a-preset)))
      (cf-assert-false! "resolve-bad-entry-in-cat" (resolve-workload-preset 'broken bad-cat)))

    ;; 3. Serving envelope boundary checks (all valid + every failing boundary)
    (cf-assert-false! "env-non-hash" (workload-preset-serving-envelope-valid? 'not-hash))
    (let ((mk-sp (lambda (sl tw hs yd te tt at)
                   (hash ("slice-us" sl) ("max-tree-width" tw) ("host-share-pct" hs)
                         ("vsync-yield-us" yd) ("enable-thinking" te)
                         ("thinking-max-tokens" tt) ("answer-max-tokens" at)))))
      (cf-assert-true! "env-valid-think-off" (workload-preset-serving-envelope-valid? (mk-sp 800 4 75 0 #f 0 128)))
      (cf-assert-true! "env-valid-think-on" (workload-preset-serving-envelope-valid? (mk-sp 800 4 100 200 #t 512 128)))
      (cf-assert-false! "env-zero-slice" (workload-preset-serving-envelope-valid? (mk-sp 0 4 75 0 #f 0 128)))
      (cf-assert-false! "env-zero-tree" (workload-preset-serving-envelope-valid? (mk-sp 800 0 75 0 #f 0 128)))
      (cf-assert-false! "env-share-zero" (workload-preset-serving-envelope-valid? (mk-sp 800 4 0 0 #f 0 128)))
      (cf-assert-false! "env-share-101" (workload-preset-serving-envelope-valid? (mk-sp 800 4 101 0 #f 0 128)))
      (cf-assert-false! "env-neg-yield" (workload-preset-serving-envelope-valid? (mk-sp 800 4 75 -1 #f 0 128)))
      (cf-assert-false! "env-disabled-think-nonzero" (workload-preset-serving-envelope-valid? (mk-sp 800 4 75 0 #f 64 128)))
      (cf-assert-false! "env-neg-think" (workload-preset-serving-envelope-valid? (mk-sp 800 4 75 0 #t -1 128)))
      (cf-assert-false! "env-zero-ans" (workload-preset-serving-envelope-valid? (mk-sp 800 4 75 0 #f 0 0))))

    ;; 4. Preset validity, POO inheritance, summary hash, and bundle JSON projection
    (cf-assert-true! "base-valid" (workload-preset-valid? WorkloadPresetBase.))
    (cf-assert-false! "non-obj-invalid" (workload-preset-valid? #f))
    (cf-assert-false! "empty-title-invalid"
      (workload-preset-valid? (.cc WorkloadPresetBase. title: "")))
    (cf-assert-false! "bad-patch-invalid"
      (workload-preset-valid? (.cc WorkloadPresetBase. headroom-patch: "not-a-hash")))

    (let* ((custom (.cc InteractiveLowLatencyPreset.
                        preset-id: 'custom-full
                        headroom-patch: (hash ("reserve-pct" 15))
                        tile-catalog-patch: (hash ("epoch" 2))))
           (sum (workload-preset->summary-hash custom))
           (js1 (workload-preset->bundle-json custom))
           (js2 (workload-preset->bundle-json custom expected-digest: "fnv64:0123456789abcdef"))
           (ep-sum (workload-preset->summary-hash EpistemicAnnihilationVerifiedPreset.)))
      (cf-assert-true! "custom-valid" (workload-preset-valid? custom))
      (cf-assert-true! "custom-summary-id" (string=? (hash-get sum "preset_id") "custom-full"))
      (cf-assert-eq! "custom-domains-count" (length (hash-get sum "target_domains")) 5)
      (cf-assert-true! "ep-summary-has-annih"
        (hash-table? (hash-get (hash-get ep-sum "domains") "epistemic-annihilation")))
      (cf-assert-true! "bundle-json-no-digest" (and (string? js1) (fx> (string-length js1) 20)))
      (cf-assert-true! "bundle-json-with-digest"
        (string=? (hash-get (string->json js2 (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
                            "expected_digest")
                  "fnv64:0123456789abcdef"))
      (cf-assert-rejects! "summary-bad-preset" (lambda () (workload-preset->summary-hash 'bad)))
      (cf-assert-rejects! "bundle-bad-preset" (lambda () (workload-preset->bundle-json 'bad)))
      (cf-assert-rejects! "bundle-empty-digest"
        (lambda () (workload-preset->bundle-json custom expected-digest: "")))
      (cf-assert-rejects! "bundle-int-digest"
        (lambda () (workload-preset->bundle-json custom expected-digest: 42)))))

  worker-step!:
  (lambda (_ctx _tid iter)
    (let* ((pid (vector-ref +preset-order+ (fxmodulo iter 5)))
           (p   (resolve-workload-preset pid))
           (js  (workload-preset->bundle-json p expected-digest: "fnv64:deadbeef")))
      (cf-assert-true! "conc-preset-ok" (workload-preset-valid? p))
      (cf-assert-true! "conc-bundle-ok" (fx> (string-length js) 20))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((sl  (cf-jint (cf-jref final-st "sliceUs")))
          (tw  (cf-jint (cf-jref final-st "treeWidth")))
          (hs  (cf-jint (cf-jref final-st "hostSharePct")))
          (te? (cf-jbool (cf-jref final-st "thinkingEnabled")))
          (tt  (cf-jint (cf-jref final-st "thinkingMaxTokens")))
          (at  (cf-jint (cf-jref final-st "answerMaxTokens"))))
      (let ((bad-sp (hash ("slice-us" sl) ("max-tree-width" tw) ("host-share-pct" hs)
                          ("vsync-yield-us" 0) ("enable-thinking" te?)
                          ("thinking-max-tokens" tt) ("answer-max-tokens" at))))
        (when (not (workload-preset-serving-envelope-valid? bad-sp))
          (let ((bad-p (.cc WorkloadPresetBase. serving-patch: bad-sp)))
            (cf-assert-false! "attack-bad-preset-invalid" (workload-preset-valid? bad-p))
            (cf-assert-rejects! "attack-summary-rejects" (lambda () (workload-preset->summary-hash bad-p)))
            (cf-assert-rejects! "attack-bundle-rejects" (lambda () (workload-preset->bundle-json bad-p)))))))))

(def (main . args)
  (conformance-funflow-main! WorkloadPresetsEnvelopeSpec. args))
