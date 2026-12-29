;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-scoring
;;; Feature:   Pure scoring, deterministic tie-breaking candidate ranking,
;;;            failover decision taxonomy, constant-time admin bearer token
;;;            verification, tenant owner-key formatting, and probe health
;;;            aggregation for the Multi-Node EMMU Cluster Router EPP.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO raw `mutex-lock!`, ZERO mutable
;;; global state.

(export cluster-router-owner-key
        cluster-router-constant-time-eq?
        cluster-router-admin-authorized?
        cluster-router-score-probe
        cluster-router-sort-candidates
        cluster-router-count-probe-health
        cluster-router-classify-decision)

(import (only-in :clan/poo/object .@ .ref)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy)

;; Injective length-prefixed `(bearer-tok, resp-id)` composite key preventing
;; cross-tenant delimiter-injection collisions (`"a"+"b::c"` vs `"a::b"+"c"`).
(def (cluster-router-owner-key bearer-tok resp-id)
  (let ((tok (if (string? bearer-tok) bearer-tok "")))
    (string-append (number->string (string-length tok)) ":" tok "::" resp-id)))

;; Constant-time UTF-8 byte comparison over secret length `la` avoiding both
;; short-circuit content timing leaks and attacker-controlled length DoS.
(def (cluster-router-constant-time-eq? a b)
  (if (and (string? a) (string? b))
    (let* ((ba (string->utf8 a))
           (bb (string->utf8 b))
           (la (u8vector-length ba))
           (lb (u8vector-length bb)))
      (let lp ((i 0) (diff (fxxor la lb)))
        (if (fx>= i la)
          (fx= diff 0)
          (let ((va (u8vector-ref ba i))
                (vb (if (fx< i lb) (u8vector-ref bb i) 0)))
            (lp (fx+ i 1) (fxior diff (fxxor va vb)))))))
    #f))

;; Fail-closed constant-time admin bearer check: rejects #f or empty secret.
(def (cluster-router-admin-authorized? r bearer-tok)
  (let ((adm (.@ r admin-token)))
    (and (string? adm)
         (fx> (string-length adm) 0)
         (string? bearer-tok)
         (fx> (string-length bearer-tok) 0)
         (cluster-router-constant-time-eq? adm bearer-tok))))

(def (cluster-router-score-probe policy pr)
  (let* ((loc    (router-aref pr 'locality "cold_miss"))
         (inf    (router-aref pr 'inflight 0))
         (w-same (.ref policy 'same-model-weight))
         (w-xm   (.ref policy 'spectral-bridge-weight))
         (pen    (.ref policy 'inflight-penalty))
         (base   (cond ((string=? loc "hot_emmu_resident") w-same)
                       ((string=? loc "cross_model_spectral_bridge") w-xm)
                       (else 0.0))))
    (- base (* inf pen))))

(def (cluster-router-sort-candidates cands policy rr-cur n-back)
  (let* ((nb (max 1 n-back))
         (better?
           (lambda (a b)
             (let ((sa (cluster-router-score-probe policy a))
                   (sb (cluster-router-score-probe policy b)))
               (cond ((> sa sb) #t)
                     ((< sa sb) #f)
                     (else
                      (< (modulo (- (router-aref a 'idx 0) rr-cur) nb)
                         (modulo (- (router-aref b 'idx 0) rr-cur) nb))))))))
    (let lp ((xs cands) (sorted '()))
      (if (null? xs)
        sorted
        (lp (cdr xs)
            (let ins ((item (car xs)) (ys sorted))
              (cond ((null? ys) (list item))
                    ((better? item (car ys)) (cons item ys))
                    (else (cons (car ys) (ins item (cdr ys)))))))))))

(def (cluster-router-count-probe-health probes)
  (let lp ((xs probes) (healthy 0) (sleeping 0))
    (if (null? xs)
      (values healthy sleeping)
      (let ((pr (car xs)))
        (lp (cdr xs)
            (if (router-aref pr 'healthy #f) (fx+ healthy 1) healthy)
            (if (router-aref pr 'sleeping #f) (fx+ sleeping 1) sleeping))))))

(def (cluster-router-classify-decision attempt migrated? pref-down? loc)
  (cond
   ((> attempt 0) "failover_503_retry")
   (migrated? "failover_state_migrated")
   (pref-down? "failover_primary_sleeping")
   ((string=? loc "hot_emmu_resident") "hot_emmu_resident")
   ((string=? loc "cross_model_spectral_bridge") "cross_model_spectral_bridge")
   (else "cold_load_balanced")))
