;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/evolution/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/evolution/types)

(include "conformance-funflow-runner.ss")

(def (%tier-by-idx i)
  (cond ((fx= i 0) 'tier-bypass)
        ((fx= i 1) 'tier-linear-delta)
        ((fx= i 2) 'tier-full-cold)
        ((fx= i 3) 'tier-decline)
        (else 'tier-bogus)))

(def (%route-by-idx i)
  (cond ((fx= i 0) 'live-reuse-kv)
        ((fx= i 1) 'live-recompute-kv)
        ((fx= i 2) 'quiescent-reuse-kv)
        ((fx= i 3) 'isolated-eval)
        ((fx= i 4) 'decline)
        (else 'bogus-route)))

(.def (CompilerEvolutionTypesSpec. @ ConformanceFunflowSpec.)
  target-name:          "compiler-evolution-types-and-envelope-safety"
  source-path:          "compiler/evolution/types.ss"
  boundary-probe-id:    "compiler-evolution-types-and-envelope-safety:bounds"
  concurrency-probe-id: "compiler-evolution-types-and-envelope-safety:p8-storm"
  attack-probe-id:      "compiler-evolution-types-and-envelope-safety:attack:bad-mode-or-route"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((nm (cf-jint (cf-jref st "numericMode")))
           (vt (cf-jint (cf-jref st "validTime")))
           (kt (cf-jint (cf-jref st "knowledgeTime")))
           (ti (cf-jint (cf-jref st "tierIdx")))
           (ri (cf-jint (cf-jref st "routeIdx")))
           (rc (cf-jint (cf-jref st "recalledCount")))
           (pd (make-producer-digest 1 0 nm 16))
           (cut (make-bitemporal-cut vt kt))
           (tier (%tier-by-idx ti))
           (route (%route-by-idx ri))
           (mtd (make-marlin-tier-decision tier (list tier) #f 0 12 "ok"))
           (qr  (make-qualification-receipt "sha-replay" route (list route) 1 #t #t #t 'published))
           (qp  (make-quarantine-promotion-result #t 'verified 'recallable rc)))
      (cf-assert-true! "replay-pd" (element? ProducerDigestType pd))
      (cf-assert-true! "replay-cut" (element? BiTemporalCutType cut))
      (cf-assert-true! "replay-mtd" (element? MarlinTierDecisionType mtd))
      (cf-assert-true! "replay-qr" (element? QualificationReceiptType qr))
      (cf-assert-true! "replay-qp" (element? QuarantinePromotionResultType qp))))

  boundary-check!:
  (lambda ()
    ;; 1. O(1) closed enum predicates
    (for-each (lambda (s) (cf-assert-true! "plane-ok" (evolution-target-plane? s)))
              '(grammar policy graph-region native-kernel))
    (cf-assert-false! "plane-bad" (evolution-target-plane? 'unknown))
    (cf-assert-false! "plane-non-sym" (evolution-target-plane? "grammar"))

    (for-each (lambda (s) (cf-assert-true! "trust-ok" (evolution-trust-domain? s)))
              '(managed-logic native-prod native-eval))
    (cf-assert-false! "trust-bad" (evolution-trust-domain? 'untrusted))
    (cf-assert-false! "trust-non-sym" (evolution-trust-domain? 1))

    (for-each (lambda (s) (cf-assert-true! "tier-ok" (marlin-tier-symbol? s)))
              '(tier-bypass tier-linear-delta tier-full-cold tier-decline))
    (cf-assert-false! "tier-bad" (marlin-tier-symbol? 'tier-x))

    (for-each (lambda (s) (cf-assert-true! "route-ok" (qualification-route-symbol? s)))
              '(live-reuse-kv live-recompute-kv quiescent-reuse-kv isolated-eval decline))
    (cf-assert-false! "route-bad" (qualification-route-symbol? 'route-x))

    (for-each (lambda (s) (cf-assert-true! "status-ok" (qualification-status-symbol? s)))
              '(published sandboxed declined))
    (cf-assert-false! "status-bad" (qualification-status-symbol? 'pending))

    (for-each (lambda (s) (cf-assert-true! "verdict-ok" (calibration-verdict-symbol? s)))
              '(promote calibrated-reject decline))
    (cf-assert-false! "verdict-bad" (calibration-verdict-symbol? 'maybe))

    (for-each (lambda (s) (cf-assert-true! "memtier-ok" (quarantine-memory-tier-symbol? s)))
              '(quarantined recallable rejected))
    (cf-assert-false! "memtier-bad" (quarantine-memory-tier-symbol? 'cold))

    (for-each (lambda (s) (cf-assert-true! "wf-ok" (context-graph-wire-format? s)))
              '("compact-canonical" "sorted-json" "canonical-sexpr"))
    (cf-assert-false! "wf-bad" (context-graph-wire-format? "xml"))
    (cf-assert-false! "wf-non-str" (context-graph-wire-format? 'sorted-json))

    (for-each (lambda (r)
                (cf-assert-true! "srv-route-ok" (admitted-server-route? r))
                (cf-assert-true! "srv-route-type" (element? AdmittedServerRouteType r)))
              '("/v1/chat/completions" "/v1/completions" "/health" "/v1/models" "/metrics"))
    (cf-assert-false! "srv-route-bad" (admitted-server-route? "/v1/secret"))
    (cf-assert-false! "srv-route-non-str" (admitted-server-route? 'health))

    ;; 2. Hardened struct domain validators (exact 0 / -1 / 1 / 2 boundaries)
    (let ((pd0 (make-producer-digest 0 0 0 0))
          (pd1 (make-producer-digest 7 12 1 16)))
      (cf-assert-true! "pd0-ok" (element? ProducerDigestType pd0))
      (cf-assert-true! "pd1-ok" (element? ProducerDigestType pd1))
      (cf-assert-false! "pd-non-struct" (producer-digest-valid? 42))
      (cf-assert-false! "pd-neg-w" (producer-digest-valid? (make-producer-digest -1 0 1 0)))
      (cf-assert-false! "pd-neg-pl" (producer-digest-valid? (make-producer-digest 0 -1 1 0)))
      (cf-assert-false! "pd-bad-nm-neg" (producer-digest-valid? (make-producer-digest 0 0 -1 0)))
      (cf-assert-false! "pd-bad-nm-2" (producer-digest-valid? (make-producer-digest 0 0 2 0)))
      (cf-assert-false! "pd-neg-kv" (producer-digest-valid? (make-producer-digest 0 0 1 -1)))

      ;; CandidateEnvelope
      (cf-assert-true! "ce-ok"
        (element? CandidateEnvelopeType
          (make-candidate-envelope "sha-abc" 'grammar 'managed-logic #t 0 0 pd1 '(1 2))))
      (cf-assert-false! "ce-empty-sha"
        (candidate-envelope-valid?
          (make-candidate-envelope "" 'grammar 'managed-logic #t 0 0 pd1 '())))
      (cf-assert-false! "ce-bad-plane"
        (candidate-envelope-valid?
          (make-candidate-envelope "sha" 'bogus 'managed-logic #t 0 0 pd1 '())))
      (cf-assert-false! "ce-bad-trust"
        (candidate-envelope-valid?
          (make-candidate-envelope "sha" 'grammar 'bogus #t 0 0 pd1 '())))
      (cf-assert-false! "ce-neg-rev"
        (candidate-envelope-valid?
          (make-candidate-envelope "sha" 'grammar 'managed-logic #t -1 0 pd1 '())))
      (cf-assert-false! "ce-neg-ws"
        (candidate-envelope-valid?
          (make-candidate-envelope "sha" 'grammar 'managed-logic #t 0 -1 pd1 '())))
      (cf-assert-false! "ce-bad-pd"
        (candidate-envelope-valid?
          (make-candidate-envelope "sha" 'grammar 'managed-logic #t 0 0 (make-producer-digest 0 0 2 0) '())))

      ;; KvRootDescriptor & BiTemporalCut
      (cf-assert-true! "kv-ok" (element? KvRootDescriptorType (make-kv-root-descriptor 0 pd0 0 #t)))
      (cf-assert-false! "kv-neg-root" (kv-root-descriptor-valid? (make-kv-root-descriptor -1 pd0 0 #t)))
      (cf-assert-false! "kv-neg-tok" (kv-root-descriptor-valid? (make-kv-root-descriptor 0 pd0 -1 #t)))
      (cf-assert-false! "kv-bad-pd" (kv-root-descriptor-valid? (make-kv-root-descriptor 0 (make-producer-digest 0 0 9 0) 0 #t)))
      (cf-assert-true! "cut-zero-ok" (element? BiTemporalCutType (make-bitemporal-cut 0 0)))
      (cf-assert-false! "cut-neg-vt" (bitemporal-cut-valid? (make-bitemporal-cut -1 0)))
      (cf-assert-false! "cut-neg-kt" (bitemporal-cut-valid? (make-bitemporal-cut 0 -1)))

      ;; MarlinTierDecision, QualificationReceipt, CalibrationReport, QuarantinePromotionResult
      (cf-assert-true! "mtd-ok"
        (element? MarlinTierDecisionType (make-marlin-tier-decision 'tier-bypass '(tier-bypass tier-decline) #f 0 0 #f)))
      (cf-assert-false! "mtd-bad-tier"
        (marlin-tier-decision-valid? (make-marlin-tier-decision 'bogus '(tier-bypass) #f 0 0 #f)))
      (cf-assert-false! "mtd-bad-adm"
        (marlin-tier-decision-valid? (make-marlin-tier-decision 'tier-bypass '(tier-bypass bogus) #f 0 0 #f)))
      (cf-assert-false! "mtd-neg-think"
        (marlin-tier-decision-valid? (make-marlin-tier-decision 'tier-bypass '(tier-bypass) #f -1 0 #f)))
      (cf-assert-false! "mtd-neg-saved"
        (marlin-tier-decision-valid? (make-marlin-tier-decision 'tier-bypass '(tier-bypass) #f 0 -1 #f)))

      (cf-assert-true! "qr-ok"
        (element? QualificationReceiptType
          (make-qualification-receipt "sha-1" 'live-reuse-kv '(live-reuse-kv decline) 0 #t #t #t 'published)))
      (cf-assert-false! "qr-empty-sha"
        (qualification-receipt-valid?
          (make-qualification-receipt "" 'live-reuse-kv '(live-reuse-kv) 0 #t #t #t 'published)))
      (cf-assert-false! "qr-bad-route"
        (qualification-receipt-valid?
          (make-qualification-receipt "sha-1" 'bogus '(live-reuse-kv) 0 #t #t #t 'published)))
      (cf-assert-false! "qr-bad-adm-route"
        (qualification-receipt-valid?
          (make-qualification-receipt "sha-1" 'live-reuse-kv '(live-reuse-kv bogus) 0 #t #t #t 'published)))
      (cf-assert-false! "qr-neg-ep"
        (qualification-receipt-valid?
          (make-qualification-receipt "sha-1" 'live-reuse-kv '(live-reuse-kv) -1 #t #t #t 'published)))
      (cf-assert-false! "qr-bad-status"
        (qualification-receipt-valid?
          (make-qualification-receipt "sha-1" 'live-reuse-kv '(live-reuse-kv) 0 #t #t #t 'bogus)))

      (cf-assert-true! "cal-ok"
        (element? CalibrationReportType
          (make-calibration-report 'promote '(promote decline) #f -10 '() '())))
      (cf-assert-false! "cal-bad-verdict"
        (calibration-report-valid?
          (make-calibration-report 'bogus '(promote) #f 0 '() '())))
      (cf-assert-false! "cal-bad-adm"
        (calibration-report-valid?
          (make-calibration-report 'promote '(promote bogus) #f 0 '() '())))

      (cf-assert-true! "qp-ok"
        (element? QuarantinePromotionResultType
          (make-quarantine-promotion-result #f 'quarantine 'quarantined 0)))
      (cf-assert-false! "qp-bad-tier"
        (quarantine-promotion-result-valid?
          (make-quarantine-promotion-result #f 'bad 'bogus 0)))
      (cf-assert-false! "qp-neg-count"
        (quarantine-promotion-result-valid?
          (make-quarantine-promotion-result #f 'bad 'quarantined -1))))

    ;; 3. Single-lookup sentinel OpenAI envelope types + empty-id fallback fix
    (let ((fu-ok (hash ("id" "") ("subject_key" 7) ("valid" #t) ("retract" #f) ("valid_time" 0) ("knowledge_time" 0)))
          (fu-bad-empty (hash ("id" "")))
          (fu-bad-vt (hash ("id" "fact-1") ("valid_time" -1)))
          (fu-bad-bool (hash ("id" "fact-1") ("valid" "yes")))
          (cg-ok (hash ("root_id" "r1") ("nodes" '(1)) ("wire_format" "sorted-json")
                       ("producer_digest" (hash ("weights_id" 0) ("prefix_layer" 0) ("numeric_mode" 1) ("kv_layout" 0)))))
          (cg-bad-nm (hash ("root_id" "r1") ("producer_digest" (hash ("numeric_mode" 2)))))
          (cg-bad-wf (hash ("root_id" "r1") ("wire_format" "yaml")))
          (cc-ok (hash ("query_digest" 99) ("query_cut" (hash ("valid_time" 0) ("knowledge_time" 0)))
                       ("dep_keys" '("a" 1)) ("policy_authorized" #t) ("taint_clean" #t)))
          (cc-bad-cut (hash ("query_digest" 99) ("query_cut" (hash ("valid_time" -1) ("knowledge_time" 0))))))
      (cf-assert-true! "fu-empty-id-fallback-ok" (element? FactUpdateItemType fu-ok))
      (cf-assert-false! "fu-empty-id-only-bad" (element? FactUpdateItemType fu-bad-empty))
      (cf-assert-false! "fu-neg-vt-bad" (element? FactUpdateItemType fu-bad-vt))
      (cf-assert-false! "fu-bad-bool" (element? FactUpdateItemType fu-bad-bool))
      (cf-assert-true! "cg-ok" (element? ContextGraphEnvelopeType cg-ok))
      (cf-assert-false! "cg-bad-nm" (element? ContextGraphEnvelopeType cg-bad-nm))
      (cf-assert-false! "cg-bad-wf" (element? ContextGraphEnvelopeType cg-bad-wf))
      (cf-assert-true! "cc-ok" (element? CausalContextEnvelopeType cc-ok))
      (cf-assert-false! "cc-bad-cut" (element? CausalContextEnvelopeType cc-bad-cut))
      (cf-assert-true! "req-ok"
        (element? CanonicalOpenAIGenerateRequestType
          (hash ("fact_updates" (list fu-ok)) ("context_graph" cg-ok) ("causal_context" cc-ok))))
      (cf-assert-false! "req-bad-cg"
        (element? CanonicalOpenAIGenerateRequestType (hash ("context_graph" cg-bad-wf))))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((nm (fxmodulo (fx+ tid iter) 2))
           (pd (make-producer-digest tid iter nm 16))
           (cut (make-bitemporal-cut tid iter)))
      (cf-assert-true! "w-pd" (element? ProducerDigestType pd))
      (cf-assert-true! "w-cut" (element? BiTemporalCutType cut))
      (cf-assert-true! "w-route" (admitted-server-route? "/v1/chat/completions"))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((nm (cf-jint (cf-jref final-st "numericMode")))
          (vt (cf-jint (cf-jref final-st "validTime")))
          (kt (cf-jint (cf-jref final-st "knowledgeTime")))
          (ti (cf-jint (cf-jref final-st "tierIdx")))
          (ri (cf-jint (cf-jref final-st "routeIdx")))
          (rc (cf-jint (cf-jref final-st "recalledCount"))))
      (cf-assert-false! "attack-bad-pd" (producer-digest-valid? (make-producer-digest 1 0 nm 16)))
      (cf-assert-false! "attack-bad-cut" (bitemporal-cut-valid? (make-bitemporal-cut vt kt)))
      (cf-assert-false! "attack-bad-tier" (marlin-tier-symbol? (%tier-by-idx ti)))
      (cf-assert-false! "attack-bad-route" (qualification-route-symbol? (%route-by-idx ri)))
      (cf-assert-false! "attack-bad-qp"
        (quarantine-promotion-result-valid? (make-quarantine-promotion-result #f 'attack 'quarantined rc))))))

(def (main . args)
  (conformance-funflow-main! CompilerEvolutionTypesSpec. args))
