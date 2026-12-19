;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/engine.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/evolution/engine)

(include "conformance-funflow-runner.ss")

(.def (ReasoningEvolutionEngineSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-evolution-engine-safety"
  source-path:          "reasoning/evolution/engine.ss"
  boundary-probe-id:    "reasoning-evolution-engine-safety:bounds"
  concurrency-probe-id: "reasoning-evolution-engine-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Trust-domain O(1) whitelist, config bounds & reserve budget predicates
    (cf-assert-true!  "dom-managed"   (evolution-trust-domain-valid? 'managed-logic))
    (cf-assert-true!  "dom-nprod"     (evolution-trust-domain-valid? 'native-prod))
    (cf-assert-true!  "dom-neval"     (evolution-trust-domain-valid? 'native-eval))
    (cf-assert-false! "dom-rogue"     (evolution-trust-domain-valid? 'rogue-domain))
    (cf-assert-false! "dom-non-sym"   (evolution-trust-domain-valid? "managed-logic"))

    (cf-assert-true!  "cfg-ok-16-4"   (evolution-engine-config-valid? 16 4))
    (cf-assert-true!  "cfg-ok-1-0"    (evolution-engine-config-valid? 1 0))
    (cf-assert-false! "cfg-bad-tot0"  (evolution-engine-config-valid? 0 0))
    (cf-assert-false! "cfg-bad-resn"  (evolution-engine-config-valid? 16 -1))
    (cf-assert-false! "cfg-bad-resge" (evolution-engine-config-valid? 16 16))
    (cf-assert-false! "cfg-bad-type"  (evolution-engine-config-valid? "16" 4))

    (cf-assert-true!  "bud-prot-ok"   (evolution-engine-budget-valid? 15 11 4 #t))
    (cf-assert-false! "bud-prot-low"  (evolution-engine-budget-valid? 15 12 4 #t))
    (cf-assert-true!  "bud-unprot-ok" (evolution-engine-budget-valid? 15 15 4 #f))
    (cf-assert-false! "bud-neg-extra" (evolution-engine-budget-valid? 15 -1 4 #t))

    ;; 2. Exhaustive zero-alloc route table & best-route selector parity
    (cf-assert-eq! "rt-unhealthy"   (admissible-evolution-routes 'managed-logic #t #f #t #t #t) '(decline))
    (cf-assert-eq! "rt-neval"       (admissible-evolution-routes 'native-eval #f #t #f #f #f) '(decline isolated-eval))
    (cf-assert-eq! "rt-nprod-unc"   (admissible-evolution-routes 'native-prod #f #t #t #t #t) '(decline))
    (cf-assert-eq! "rt-unknown"     (admissible-evolution-routes 'rogue #t #t #t #t #t) '(decline))
    (cf-assert-eq! "rt-all-mng"     (admissible-evolution-routes 'managed-logic #t #t #t #t #t)
                                    '(decline live-reuse-kv live-recompute-kv quiescent-reuse-kv))
    (cf-assert-eq! "rt-live-reuse"  (admissible-evolution-routes 'native-prod #t #t #t #t #f)
                                    '(decline live-reuse-kv live-recompute-kv))
    (cf-assert-eq! "rt-live-recomp" (admissible-evolution-routes 'managed-logic #t #t #f #t #f)
                                    '(decline live-recompute-kv))
    (cf-assert-eq! "rt-quiesc-only" (admissible-evolution-routes 'managed-logic #t #t #t #f #t)
                                    '(decline quiescent-reuse-kv))
    (cf-assert-eq! "rt-none-avail"  (admissible-evolution-routes 'managed-logic #t #t #f #f #f)
                                    '(decline))
    ;; Pre-interned zero-alloc eq? identity check
    (cf-assert-true! "rt-eq-intern"
      (eq? (admissible-evolution-routes 'managed-logic #t #t #t #t #t)
           (admissible-evolution-routes 'native-prod #t #t #t #t #t)))

    (cf-assert-eq! "sel-unhealthy" (evolution-select-best-route 'managed-logic #t #f #t #t #t) 'decline)
    (cf-assert-eq! "sel-neval"     (evolution-select-best-route 'native-eval #f #t #f #f #f) 'isolated-eval)
    (cf-assert-eq! "sel-quiesc"    (evolution-select-best-route 'managed-logic #t #t #t #t #t) 'quiescent-reuse-kv)
    (cf-assert-eq! "sel-reuse"     (evolution-select-best-route 'native-prod #t #t #t #t #f) 'live-reuse-kv)
    (cf-assert-eq! "sel-recomp"    (evolution-select-best-route 'managed-logic #t #t #f #t #f) 'live-recompute-kv)
    (cf-assert-eq! "sel-decline"   (evolution-select-best-route 'managed-logic #t #t #f #f #f) 'decline)
    (cf-assert-eq! "sel-nprod-unc" (evolution-select-best-route 'native-prod #f #t #t #t #t) 'decline)

    ;; 3. Fail-closed constructor & live evolution engine transitions
    (let ((hw (default-noop-evolution-hw-actuator)))
      (cf-assert-true! "hw-pred"      (evolution-hw-actuator? hw))
      (cf-assert-true! "cfg-err-0"    (cf-rejects-error? (lambda () (create-evolution-engine 0 0 hw))))
      (cf-assert-true! "cfg-err-res"  (cf-rejects-error? (lambda () (create-evolution-engine 16 16 hw))))
      (cf-assert-true! "hw-err-bad"   (cf-rejects-error? (lambda () (create-evolution-engine 16 4 #f))))

      (let ((eng (create-evolution-engine 16 4 hw)))
        (cf-assert-true! "admit-nonhash-err" (cf-rejects-error? (lambda () (evolution-engine-admit! eng #f))))
        (let ((snap0 (evolution-engine-epoch-snapshot eng)))
          (cf-assert-eq! "snap0-ep"   (hash-get snap0 "epoch_id") 1)
          (cf-assert-eq! "snap0-hlth" (hash-get snap0 "worker_healthy") #t))

        ;; Valid managed-logic publication with bound receipt_artifact_sha256 bumps epoch 1 -> 2
        (let ((r-pub (evolution-engine-admit!
                       eng
                       (hash ("artifact_sha256" "sha-pub-1")
                             ("trust_domain" "managed-logic")
                             ("certified" #t)
                             ("extra_workspace_cells" 2)
                             ("expected_epoch" 1)
                             ("calibration" (hash ("receipt_artifact_sha256" "sha-pub-1")))))))
          (cf-assert-eq! "pub-status" (hash-get r-pub "status") "published")
          (cf-assert-eq! "pub-epoch"  (hash-get r-pub "published_epoch") 2)
          (cf-assert-eq! "pub-route"  (hash-get r-pub "selected_route") "live-reuse-kv"))

        ;; Stale expected_epoch declined
        (let ((r-stale (evolution-engine-admit!
                         eng
                         (hash ("artifact_sha256" "sha-stale")
                               ("trust_domain" "managed-logic")
                               ("certified" #t)
                               ("expected_epoch" 1)))))
          (cf-assert-eq! "stale-status" (hash-get r-stale "status") "declined")
          (cf-assert-eq! "stale-epoch"  (hash-get r-stale "published_epoch") 2))

        ;; Isolated native-eval sandboxed without bumping epoch
        (let ((r-eval (evolution-engine-admit!
                        eng
                        (hash ("artifact_sha256" "sha-eval")
                              ("trust_domain" "native-eval")
                              ("expected_epoch" 2)))))
          (cf-assert-eq! "eval-status" (hash-get r-eval "status") "sandboxed")
          (cf-assert-eq! "eval-epoch"  (hash-get r-eval "published_epoch") 2))

        ;; Uncertified native-prod declined
        (let ((r-unc (evolution-engine-admit!
                       eng
                       (hash ("artifact_sha256" "sha-unc")
                             ("trust_domain" "native-prod")
                             ("certified" #f)
                             ("expected_epoch" 2)))))
          (cf-assert-eq! "unc-status" (hash-get r-unc "status") "declined")
          (cf-assert-eq! "unc-route"  (hash-get r-unc "selected_route") "decline"))

        ;; Peer-B reserve overflow declined
        (let ((r-bud (evolution-engine-admit!
                       eng
                       (hash ("artifact_sha256" "sha-bud")
                             ("trust_domain" "managed-logic")
                             ("certified" #t)
                             ("extra_workspace_cells" 12)
                             ("peer_b_protected" #t)
                             ("expected_epoch" 2)))))
          (cf-assert-eq! "bud-status" (hash-get r-bud "status") "declined")
          (cf-assert-eq! "bud-ok-f"   (hash-get r-bud "peer_budget_ok") #f))

        ;; Anti-hallucination calibration catches forged llm_claimed_pass with bad receipt
        (let ((r-hal (evolution-engine-admit!
                       eng
                       (hash ("artifact_sha256" "sha-hal")
                             ("trust_domain" "managed-logic")
                             ("certified" #t)
                             ("expected_epoch" 2)
                             ("calibration" (hash ("command_receipt_verified" #f)
                                                  ("llm_claimed_pass" #t)))))))
          (cf-assert-eq! "hal-status" (hash-get r-hal "status") "calibrated-rejected")
          (cf-assert-eq! "hal-epoch"  (hash-get r-hal "published_epoch") 2))

        ;; Worker reset
        (let ((r-rst (evolution-engine-reset-worker! eng)))
          (cf-assert-eq! "rst-status" (hash-get r-rst "status") "reset-ok")
          (cf-assert-eq! "rst-hlth"   (hash-get r-rst "worker_healthy") #t)))))

  state-check!:
  (lambda (st _idx)
    (let* ((tot  (cf-jint  (cf-jref st "totalCells")))
           (res  (cf-jint  (cf-jref st "peerReserve")))
           (free (cf-jint  (cf-jref st "freeCells")))
           (ep   (cf-jint  (cf-jref st "epochId")))
           (hlth (cf-jbool (cf-jref st "workerHealthy")))
           (cert (cf-jbool (cf-jref st "certified")))
           (uo   (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-cfg-ok"    (evolution-engine-config-valid? tot res))
      (cf-assert-true!  "st-bud-ok"    (evolution-engine-budget-valid? free 0 res #t))
      (cf-assert-true!  "st-ep-pos"    (fx>= ep 1))
      (cf-assert-eq!    "st-route"     (evolution-select-best-route 'native-prod cert hlth #t #t #f) 'live-reuse-kv)))

  concurrency-step!:
  (lambda (wid it)
    (let* ((kv? (fx= (fxmodulo (fx+ wid it) 2) 0))
           (q?  (fx= (fxmodulo (fx+ wid (fx* it 3)) 2) 0))
           (rts (admissible-evolution-routes 'managed-logic #t #t kv? #t q?))
           (sel (evolution-select-best-route 'managed-logic #t #t kv? #t q?)))
      (cf-assert-true! "w-sel-in-rts" (if (memq sel rts) #t #f))
      (cf-assert-true! "w-dom-ok"     (evolution-trust-domain-valid? 'native-prod))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((res  (cf-jint  (cf-jref final-st "peerReserve")))
           (free (cf-jint  (cf-jref final-st "freeCells")))
           (hlth (cf-jbool (cf-jref final-st "workerHealthy")))
           (cert (cf-jbool (cf-jref final-st "certified"))))
      (cf-assert-eq!    "attack-uncert-declined"
        (evolution-select-best-route 'native-prod cert hlth #t #t #t) 'decline)
      (cf-assert-false! "attack-reserve-underflow-rejected"
        (evolution-engine-budget-valid? free 0 res #t)))))

(def (main . args)
  (conformance-funflow-main! ReasoningEvolutionEngineSafetySpec. args))
