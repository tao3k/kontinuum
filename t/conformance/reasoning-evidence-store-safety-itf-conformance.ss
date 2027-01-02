;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evidence/store.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/reasoning/evidence/store)

(include "conformance-funflow-runner.ss")

;; Hoisted shared store & producer-digest for true p8 multicore read/seal stress.
(def %p8-shared-pd (make-producer-digest 100 200 1 16))
(def %p8-shared-estore
  (let ((es (create-evidence-store)))
    (evidence-store-seal! es 4242 %p8-shared-pd 10 5 '("F1") #t #t #t 8 "cached")
    es))

(.def (ReasoningEvidenceStoreSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-evidence-store-safety"
  source-path:          "reasoning/evidence/store.ss"
  boundary-probe-id:    "reasoning-evidence-store-safety:bounds"
  concurrency-probe-id: "reasoning-evidence-store-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed state, producer-digest & provenance/seal input validators
    (cf-assert-true!  "sealed"  (evidence-store-sealed?))
    (cf-assert-true!  "pd-ok"   (producer-digest-valid? (make-producer-digest 1 0 1 16)))
    (cf-assert-false! "pd-neg1" (producer-digest-valid? (make-producer-digest -1 0 1 16)))
    (cf-assert-false! "pd-neg2" (producer-digest-valid? (make-producer-digest 1 -1 1 16)))
    (cf-assert-false! "pd-neg3" (producer-digest-valid? (make-producer-digest 1 0 -1 16)))
    (cf-assert-false! "pd-neg4" (producer-digest-valid? (make-producer-digest 1 0 1 -1)))
    (cf-assert-false! "pd-non"  (producer-digest-valid? 'bad))
    (cf-assert-true!  "pv-ok"   (evidence-provenance-inputs-valid? "qwen" "g1" "abi1" 0))
    (cf-assert-false! "pv-m0"   (evidence-provenance-inputs-valid? "" "g1" "abi1" 0))
    (cf-assert-false! "pv-g0"   (evidence-provenance-inputs-valid? "qwen" "" "abi1" 0))
    (cf-assert-false! "pv-a0"   (evidence-provenance-inputs-valid? "qwen" "g1" "" 0))
    (cf-assert-false! "pv-ep"   (evidence-provenance-inputs-valid? "qwen" "g1" "abi1" -1))
    (cf-assert-true!  "pv-err"  (cf-rejects-error? (lambda () (evidence-store-build-provenance-seal "" "g1" "abi1" 0))))
    (let ((s1 (evidence-store-build-provenance-seal "qwen" "g1" "abi1" 1))
          (s2 (evidence-store-build-provenance-seal "qwen" "g1" "abi1" 1))
          (s3 (evidence-store-build-provenance-seal "qwen" "g1" "abi1" 2)))
      (cf-assert-true!  "pv-eq"  (evidence-store-provenance-matches? s1 s2))
      (cf-assert-false! "pv-neq" (evidence-store-provenance-matches? s1 s3)))
    (let ((pd (hash->producer-digest (producer-digest->hash (make-producer-digest 7 2 1 16)))))
      (cf-assert-true! "pd-rt"  (producer-digest-equal? pd (make-producer-digest 7 2 1 16)))
      (cf-assert-true! "pd-str" (equal? (producer-digest->string pd) "7:2:1:16"))
      (cf-assert-true! "si-ok"  (evidence-seal-inputs-valid? pd 10 5 12 default-valid-time-domain default-knowledge-time-domain))
      (cf-assert-false! "si-vt" (evidence-seal-inputs-valid? pd -1 5 12 default-valid-time-domain default-knowledge-time-domain))
      (cf-assert-false! "si-kt" (evidence-seal-inputs-valid? pd 10 -1 12 default-valid-time-domain default-knowledge-time-domain))
      (cf-assert-false! "si-tk" (evidence-seal-inputs-valid? pd 10 5 -1 default-valid-time-domain default-knowledge-time-domain))
      (cf-assert-false! "si-vd" (evidence-seal-inputs-valid? pd 10 5 12 "" default-knowledge-time-domain))
      (cf-assert-false! "si-kd" (evidence-seal-inputs-valid? pd 10 5 12 default-valid-time-domain "")))

    ;; 2. Seal fail-closed paths, quarantine anti-self-endorsement, close & post-close fail-closed
    (let ((es (create-evidence-store))
          (pd (make-producer-digest 100 200 1 1)))
      (cf-assert-false! "seal-bad-in" (hash-get (evidence-store-seal! es 1 pd -1 5 '("F1") #t #t #t 4 "x") "sealed"))
      (cf-assert-false! "seal-unobs"  (hash-get (evidence-store-seal! es 1 pd 10 5 '("F1") #t #t #t 4 "x" "" default-valid-time-domain default-knowledge-time-domain 'predicted) "sealed"))
      (cf-assert-false! "seal-no0u"   (hash-get (evidence-store-seal! es 1 pd 10 5 '("F1") #t #f #t 4 "x") "sealed"))
      (let ((ok (evidence-store-seal! es 101 pd 10 5 '("F1") #t #t #t 9 "good" "" default-valid-time-domain default-knowledge-time-domain 'observed 'untrusted-ingest "propA")))
        (cf-assert-true! "seal-ok"   (hash-get ok "sealed"))
        (cf-assert-eq!   "es-cnt"    (evidence-store-count es) 1)
        (let ((ent (evidence-store-get es 101 "")))
          (cf-assert-true! "ent-ok"  (evidence-entry? ent))
          (let ((cut (string-append default-valid-time-domain ":10|" default-knowledge-time-domain ":5")))
            ;; Self-endorsement forbidden
            (let-values (((_c d1) (evidence-admit-quarantine-promotion ent cut (hash ("proposer" "propA") ("endorser" "propA") ("bound_cut" cut)))))
              (cf-assert-false! "q-self" (hash-get d1 "promoted")))
            ;; Proposer mismatch forbidden
            (let-values (((_c d2) (evidence-admit-quarantine-promotion ent cut (hash ("proposer" "other") ("endorser" "endB") ("bound_cut" cut)))))
              (cf-assert-false! "q-mis" (hash-get d2 "promoted")))
            ;; Valid independent endorser promoted
            (let-values (((_c d3) (evidence-admit-quarantine-promotion ent cut (hash ("proposer" "propA") ("endorser" "endB") ("bound_cut" cut)))))
              (cf-assert-true! "q-ok" (hash-get d3 "promoted"))))))
      (cf-assert-true!  "cl-1"    (evidence-store-close! es))
      (cf-assert-false! "cl-2"    (evidence-store-close! es))
      (cf-assert-true!  "cl-p"    (evidence-store-closed? es))
      (cf-assert-false! "cl-get"  (evidence-store-get es 101 ""))
      (cf-assert-false! "cl-seal" (hash-get (evidence-store-seal! es 102 pd 10 5 '("F1") #t #t #t 4 "x") "sealed")))

    ;; 3. Live execute-or-bypass: cold -> bypass -> cone dirty -> decline -> mid-flight mutation blocks auto-seal
    (let* ((fs (create-fact-store))
           (es (create-evidence-store))
           (p  (hash ("weights_id" 10) ("prefix_layer" 20) ("numeric_mode" 1) ("kv_layout" 1)))
           (cc (hash ("query_digest" 555) ("producer_digest" p)
                     ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                     ("dep_keys" '("K1")) ("policy_authorized" #t) ("taint_clean" #t)))
           (calls 0)
           (dec (lambda (_pr _m) (set! calls (fx+ calls 1)) (values "ok-ans" 6 #t))))
      (cf-assert-true! "tiers-ok" (pair? (admissible-causal-tiers #t #t #f #t #t #t #f)))
      (let ((cal (evidence-assess-calibration "c1" (hash ("llm_claimed_pass" #t)) #t #t "10:20:1:1")))
        (cf-assert-true! "cal-ok" (hash-table? cal)))
      (let ((r1 (evidence-store-execute-or-bypass! es fs cc "p" 16 dec)))
        (cf-assert-true! "r1-cold" (equal? (hash-get r1 "selected_tier") "tier-full-cold"))
        (cf-assert-true! "r1-auto" (hash-get r1 "auto_sealed")))
      (let ((r2 (evidence-store-execute-or-bypass! es fs cc "p" 16 dec)))
        (cf-assert-true! "r2-byp"  (equal? (hash-get r2 "selected_tier") "tier-bypass"))
        (cf-assert-eq!   "r2-call" calls 1))
      (let ((r-decl (evidence-store-execute-or-bypass!
                      es fs (hash ("query_digest" 555) ("producer_digest" p)
                                  ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                                  ("dep_keys" '("K1")) ("policy_authorized" #f) ("taint_clean" #t))
                      "p" 16 dec)))
        (cf-assert-true! "r-decl" (equal? (hash-get r-decl "selected_tier") "tier-decline")))
      ;; Mid-flight cone mutation during decode MUST block auto-seal!
      (let ((r-mid (evidence-store-execute-or-bypass!
                     es fs (hash ("query_digest" 777) ("producer_digest" p)
                                 ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                                 ("dep_keys" '("K2")) ("policy_authorized" #t) ("taint_clean" #t))
                     "p" 16
                     (lambda (_pr _m)
                       (fact-store-upsert! fs "K2" #f #f #f 10 6)
                       (values "stale" 4 #t)))))
        (cf-assert-false! "mid-no-seal" (hash-get r-mid "auto_sealed")))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (evidence-store-sealed?))
    (cf-assert-true! "p8-pd"     (producer-digest-valid? %p8-shared-pd))
    (cf-assert-true! "p8-get"    (evidence-entry? (evidence-store-get %p8-shared-estore 4242 "")))
    (let ((s (evidence-store-build-provenance-seal "m" "g" "abi" (fx+ wid iter))))
      (cf-assert-true! "p8-prov" (evidence-store-provenance-matches? s s))))

  check-state!:
  (lambda (st tag)
    (let ((lc    (cf-state-int  st "provenanceLaneCount"))
          (bad?  (cf-state-bool st "badSealOrBypassObserved"))
          (seal? (cf-state-bool st "evidenceStoreSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":lanes") lc 4)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (evidence-store-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ReasoningEvidenceStoreSafetySpec. args))
