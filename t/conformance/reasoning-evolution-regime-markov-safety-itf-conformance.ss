;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/regime-markov-predictor.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/evolution/regime-markov-predictor)

(include "conformance-funflow-runner.ss")

(def (%lw-sum lw)
  (let lp ((xs lw) (s 0))
    (if (null? xs) s (lp (cdr xs) (+ s (cdar xs))))))

(.def (ReasoningEvolutionRegimeMarkovSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-evolution-regime-markov-safety"
  source-path:          "reasoning/evolution/regime-markov-predictor.ss"
  boundary-probe-id:    "reasoning-evolution-regime-markov-safety:bounds"
  concurrency-probe-id: "reasoning-evolution-regime-markov-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Convex lane-weight blender & adaptive/confidence alpha
    (let* ((lw-a '((a . 70) (b . 20) (c . 10)))
           (lw-b '((a . 10) (b . 50) (c . 40)))
           (b0   (blend-lane-weights-convex lw-a lw-b 0))
           (b100 (blend-lane-weights-convex lw-a lw-b 100))
           (b33  (blend-lane-weights-convex lw-a lw-b 33)))
      (cf-assert-eq! "blend-0-a"   (cdr (assq 'a b0)) 70)
      (cf-assert-eq! "blend-100-a" (cdr (assq 'a b100)) 10)
      (cf-assert-eq! "blend-sum"   (%lw-sum b33) 100)
      (cf-assert-eq! "blend-33-a"  (cdr (assq 'a b33)) 52)
      (cf-assert-eq! "blend-33-b"  (cdr (assq 'b b33)) 29)
      (cf-assert-eq! "blend-33-c"  (cdr (assq 'c b33)) 19)
      ;; Fail-closed duplicate keys, negative weights, mismatched sums fall back to lw-cur
      (cf-assert-eq! "blend-dup-cur"  (cdr (assq 'a (blend-lane-weights-convex '((a . 50) (a . 50)) '((a . 50) (b . 50)) 50))) 50)
      (cf-assert-eq! "blend-dup-nxt"  (cdr (assq 'a (blend-lane-weights-convex '((a . 60) (b . 40)) '((a . 50) (a . 50)) 50))) 60)
      (cf-assert-eq! "blend-neg-nxt"  (cdr (assq 'a (blend-lane-weights-convex '((a . 60) (b . 40)) '((a . -10) (b . 110)) 50))) 60)
      (cf-assert-eq! "blend-neg-cur"  (cdr (assq 'a (blend-lane-weights-convex '((a . -10) (b . 110)) '((a . 60) (b . 40)) 50))) -10)
      (cf-assert-eq! "blend-mis-sum"  (cdr (assq 'a (blend-lane-weights-convex lw-a '((a . 10) (b . 10) (c . 10)) 50))) 70))

    (cf-assert-eq! "alpha-hit-0"   (update-adaptive-prestage-alpha 0 40 #t) 10)
    (cf-assert-eq! "alpha-hit-cap" (update-adaptive-prestage-alpha 35 40 #t) 40)
    (cf-assert-eq! "alpha-miss"    (update-adaptive-prestage-alpha 40 40 #f) 20)
    (cf-assert-eq! "alpha-cap0"    (update-adaptive-prestage-alpha 10 0 #t) 0)
    (cf-assert-eq! "scale-100"     (scale-alpha-by-confidence-x100 40 100) 40)
    (cf-assert-eq! "scale-75"      (scale-alpha-by-confidence-x100 40 75) 30)
    (cf-assert-eq! "scale-clamp"   (scale-alpha-by-confidence-x100 150 120) 100)

    ;; 2. Single-pass regime ID hygiene & hint encode/parse
    (cf-assert-true!  "id-ok"         (markov-regime-id-valid? "prefill_1-a"))
    (cf-assert-false! "id-empty"      (markov-regime-id-valid? ""))
    (cf-assert-false! "id-non-str"    (markov-regime-id-valid? 42))
    (cf-assert-false! "id-ctrl"       (markov-regime-id-valid? "bad\nid"))
    (cf-assert-false! "id-arrow"      (markov-regime-id-valid? "A->B"))
    (cf-assert-false! "id-fat-arrow"  (markov-regime-id-valid? "A=>B"))
    (cf-assert-true!  "enc-ok"        (string=? (encode-order2-transition-hint "A" "C") "A=>C"))
    (cf-assert-true!  "enc-rej-arrow" (cf-rejects-error? (lambda () (encode-order2-transition-hint "A->X" "C"))))
    (cf-assert-true!  "enc-rej-empty" (cf-rejects-error? (lambda () (encode-order2-transition-hint "" "C"))))
    (let-values (((p1 t1) (parse-transition-hint "C")))
      (cf-assert-true! "parse-o1"     (and (string=? p1 "") (string=? t1 "C"))))
    (let-values (((p2 t2) (parse-transition-hint "A=>C")))
      (cf-assert-true! "parse-o2"     (and (string=? p2 "A") (string=? t2 "C"))))
    (let-values (((pf tf) (parse-transition-hint "A=>B=>C")))
      (cf-assert-false! "parse-nest"  (or pf tf)))
    (let-values (((pf tf) (parse-transition-hint "A->B")))
      (cf-assert-false! "parse-arrow" (or pf tf)))
    (let-values (((pf tf) (parse-transition-hint "")))
      (cf-assert-false! "parse-empty" (or pf tf)))

    ;; 3. 2nd-order -> 1st-order backoff, gossip round-robin, Sybil quota, conflict shield & drift TTL
    (let ((mt (new-regime-markov-table 8 2 4 4 4 2)))
      (cf-assert-true! "mt-pred"      (regime-markov-table? mt))
      (cf-assert-true! "mt-inv-0"     (regime-markov-table-invariants-ok? mt))
      (cf-assert-true! "tx2-key"      (string=? (markov-tx2-key "A" "B") "A->B"))
      ;; Record branching hub: A->B->C (4x) and D->B->E (4x)
      (do ((i 0 (fx+ i 1))) ((fx>= i 4))
        (markov-record-local! mt "A" "B" "C")
        (markov-record-local! mt "D" "B" "E"))
      ;; Invalid IDs & self-loops silently ignored
      (markov-record-local! mt "A" "B->X" "C")
      (markov-record-local! mt "A" "B" "B")
      (let-values (((p c t ord) (markov-predict-backoff mt "A" "B" 2 75)))
        (cf-assert-true! "o2-pred-c"  (and (string? p) (string=? p "C")))
        (cf-assert-eq!   "o2-ord"     ord 2)
        (cf-assert-eq!   "o2-conf"    c 100)
        (cf-assert-eq!   "o2-tot"     t 4))
      (let-values (((p c t ord) (markov-predict-backoff mt "D" "B" 2 75)))
        (cf-assert-true! "o2-pred-e"  (and (string? p) (string=? p "E")))
        (cf-assert-eq!   "o2-ord-e"   ord 2))
      ;; Invalid min-obs / min-conf fail closed
      (let-values (((p _c _t ord) (markov-predict-backoff mt "A" "B" 0 75)))
        (cf-assert-false! "bad-mobs"  p)
        (cf-assert-eq!    "bad-mobs0" ord 0))
      (let-values (((p _c _t ord) (markov-predict-backoff mt "A" "B" 2 101)))
        (cf-assert-false! "bad-mconf" p)
        (cf-assert-eq!    "bad-mcnf0" ord 0))
      ;; Round-robin 2nd-order gossip hints on 50/50 hub B (sorted: A=>C then D=>E)
      (let ((g1 (markov-next-gossip-hint! mt "B" 2 75))
            (g2 (markov-next-gossip-hint! mt "B" 2 75)))
        (cf-assert-true! "gossip-1"   (string=? g1 "A=>C"))
        (cf-assert-true! "gossip-2"   (string=? g2 "D=>E")))
      (cf-assert-true! "gossip-bad"   (string=? (markov-next-gossip-hint! mt "B->X" 2 75) ""))

      ;; Local-authority conflict shield on settled row X->Y (4 local obs)
      (do ((i 0 (fx+ i 1))) ((fx>= i 4))
        (markov-record-local! mt "" "X" "Y"))
      (cf-assert-false! "conflict-blk" (markov-seed-federated! mt "X" "Z" 1 "peer1" #f))
      (cf-assert-true!  "conflict-cnt" (> (markov-conflict-blocks mt) 0))
      ;; Drift mark -> thaws shield, then TTL expiry re-locks it
      (markov-mark-row-drift! mt "X")
      (cf-assert-true!  "drift-yes"    (markov-row-drifting? mt "X"))
      (cf-assert-eq!    "drift-cnt-1"  (markov-drifting-row-count mt) 1)
      (cf-assert-eq!    "thaw-seed"    (markov-seed-federated! mt "X" "Z" 1 "peer1" #f) 1)
      (cf-assert-true!  "thaw-cnt"     (> (markov-shield-thaws mt) 0))
      (markov-clear-row-drift! mt "X")
      (cf-assert-false! "drift-clr"    (markov-row-drifting? mt "X"))
      ;; Drift TTL expiry via touch-seq advance
      (markov-mark-row-drift! mt "W")
      (markov-record-local! mt "" "X" "Y")
      (markov-record-local! mt "" "X" "Y")
      (cf-assert-false! "drift-exp"    (markov-row-drifting? mt "W"))
      (cf-assert-true!  "drift-exp-n"  (> (markov-drift-ttl-expirations mt) 0))

      ;; Federated 1st-order & 2nd-order seeding + Sybil quota block
      (cf-assert-eq!    "fed-o1-1"     (markov-seed-federated-hint! mt "P" "Q" 2 "peerA" #f) 2)
      (cf-assert-false! "fed-sybil"    (markov-seed-federated-hint! mt "P" "Q" 1 "peerA" #f))
      (cf-assert-true!  "sybil-cnt"    (> (markov-sybil-blocks mt) 0))
      (cf-assert-eq!    "fed-o2-ok"    (markov-seed-federated-hint! mt "P" "R=>Q" 1 "peerB" #f) 1)
      (cf-assert-false! "fed-bad-hint" (markov-seed-federated-hint! mt "P" "R->X=>Q" 1 "peerB" #f))
      (cf-assert-false! "fed-self"     (markov-seed-federated! mt "P" "P" 1 "peerB" #f))

      ;; Export & restore round-trip preserving invariants
      (let-values (((j1 j2) (markov-export-json mt)))
        (let ((mt2 (new-regime-markov-table 4 2 2 2 4 4)))
          (markov-restore-json! mt2 j1 j2)
          (cf-assert-true! "mt2-inv"   (regime-markov-table-invariants-ok? mt2))
          (cf-assert-true! "mt2-ev1"   (<= (markov-tx1-row-count mt2) 2))
          (cf-assert-true! "mt2-ev2"   (<= (markov-tx2-row-count mt2) 2))
          (cf-assert-true! "mt2-evc1"  (> (markov-tx1-evictions mt2) 0))
          (cf-assert-true! "mt2-evc2"  (> (markov-tx2-evictions mt2) 0))))))

  state-check!:
  (lambda (st _idx)
    (let* ((rc (cf-jint  (cf-jref st "rowCap")))
           (pc (cf-jint  (cf-jref st "peerCap")))
           (pu (cf-jint  (cf-jref st "peerUsed")))
           (al (cf-jint  (cf-jref st "alphaX100")))
           (cf (cf-jint  (cf-jref st "confX100")))
           (ok (cf-jbool (cf-jref st "invariantsOk")))
           (uo (cf-jbool (cf-jref st "unsafeObserved")))
           (mt (new-regime-markov-table rc pc 8 8 4 8)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-inv-ok"    (and ok (regime-markov-table-invariants-ok? mt)))
      (do ((i 0 (fx+ i 1))) ((fx>= i pu))
        (cf-assert-eq! "st-seed" (markov-seed-federated! mt "S0" "S1" 1 "peer0" #f) 1))
      (when (= pu pc)
        (cf-assert-false! "st-sybil-cap" (markov-seed-federated! mt "S0" "S1" 1 "peer0" #f)))
      (let ((sc (scale-alpha-by-confidence-x100 al cf)))
        (cf-assert-true! "st-scale-rng" (and (>= sc 0) (<= sc al))))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((mt (new-regime-markov-table 8 2 4 4 4 8))
           (r1 (string-append "r" (number->string wid)))
           (r2 (string-append "n" (number->string it))))
      (markov-record-local! mt "init" r1 r2)
      (markov-record-local! mt "init" r1 r2)
      (let-values (((p _c _t ord) (markov-predict-backoff mt "init" r1 2 75)))
        (cf-assert-true! "w-pred" (and (string? p) (string=? p r2)))
        (cf-assert-eq!   "w-ord"  ord 2))
      (cf-assert-true! "w-inv"    (regime-markov-table-invariants-ok? mt))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((pc (cf-jint (cf-jref final-st "peerCap")))
           (pu (cf-jint (cf-jref final-st "peerUsed")))
           (mt (new-regime-markov-table 4 pc 4 4 4 4)))
      (cf-assert-false! "atk-bad-id" (markov-regime-id-valid? "A->B"))
      (cf-assert-true!  "atk-enc-err" (cf-rejects-error? (lambda () (encode-order2-transition-hint "A=>B" "C"))))
      (do ((i 0 (fx+ i 1))) ((fx>= i pc))
        (markov-seed-federated! mt "A" "B" 1 "sybil" #f))
      (cf-assert-true!  "atk-pu-gt-pc" (> pu pc))
      (cf-assert-false! "atk-sybil-blk" (markov-seed-federated! mt "A" "B" 1 "sybil" #f))
      (cf-assert-true!  "atk-sybil-cnt" (> (markov-sybil-blocks mt) 0)))))

(def (main . args)
  (conformance-funflow-main! ReasoningEvolutionRegimeMarkovSafetySpec. args))
