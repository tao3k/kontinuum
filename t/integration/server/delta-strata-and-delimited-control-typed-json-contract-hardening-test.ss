;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live --no-cache E2E & Red-Team Verification Suite for ADR-0170 (REQ-JPROTO-71..75):
;;;   1. Leaf `route-contract.ss` typed extractors (`rc-opt-exact-int`, `rc-opt-bool`,
;;;      `rc-opt-finite-float`, `rc-opt-string`) rejecting JSON `false`, flonums,
;;;      truthy strings (`"false"`/`"no"`), NaN/Inf, out-of-range values, and non-hashes.
;;;   2. Auth-first `403` precedence + fail-closed `400` on `/v1/serving/head-plan`
;;;      and `/v1/serving/cache-gate` (`microkernel-serving.ss`).
;;;   3. Fail-closed `400` across `/v1/microkernel/async/{reap,plan-8d}`,
;;;      `/v1/microkernel/{governance-plan,roi}` (blocking `vocab_size=0`),
;;;      `/v1/lookahead/slack-plan` (incl. `layer_compute_us` & `ep_xfer_us`),
;;;      `/v1/traps/{reap,tax-savings}` (incl. `baseline_json_bytes`,
;;;      `baseline_reprefill_tokens`, `n_layers`), `/v1/serving/head-bank/{reap,trim}`,
;;;      `/v1/cartridges/compose`, `/v1/wavefront/subspace-plan`, `/v1/adapters/*`,
;;;      and `/v1/timelines/*`.
;;;   4. Static hygiene gate across `server/http-plane/features/microkernel-gateway/` and `server/http-plane/features/delimited-gateway/http-sse.ss`.

(import :std/test
        :std/misc/ports
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/cartridge-plane
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/subspace-wavefront
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/trap-syscall
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/lookahead-plane
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/lookahead-http
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/runtime/residency/features/subspace-head-bank/bank
        :tao3k/kontinuum/runtime/residency/features/subspace-head-bank/governor
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/rest
        :tao3k/kontinuum/runtime/residency/features/delta-strata-control/control-plane
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/timeline-binding)

(export delta-strata-and-delimited-control-typed-json-contract-hardening-test)

(def (%status-of thunk)
  (call-with-values thunk (lambda (code _ct _body) code)))

(def (%read-text path)
  (call-with-input-file path read-all-as-string))

(def (%str-has? hay needle)
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (cond
     ((fx= nn 0) #t)
     ((fx> nn hn) #f)
     (else
      (let ((lim (fx- hn nn)))
        (let lp ((i 0))
          (cond
           ((fx> i lim) #f)
           ((let ck ((k 0))
              (cond
               ((fx>= k nn) #t)
               ((char=? (string-ref hay (fx+ i k)) (string-ref needle k)) (ck (fx+ k 1)))
               (else #f))) #t)
           (else (lp (fx+ i 1))))))))))

(def (%count-lines path)
  (let ((txt (%read-text path)))
    (let lp ((i 0) (n (string-length txt)) (acc 0))
      (if (fx>= i n)
        (if (and (fx> n 0) (not (char=? (string-ref txt (fx- n 1)) #\newline)))
          (fx+ acc 1) acc)
        (lp (fx+ i 1) n (if (char=? (string-ref txt i) #\newline) (fx+ acc 1) acc))))))

(def (%max-loc-in-dir dir)
  (let lp ((files (directory-files dir)) (mx 0))
    (if (null? files)
      mx
      (let* ((f (car files))
             (p (path-expand f dir)))
        (cond
         ((eq? (file-type p) 'directory)
          (lp (cdr files) (max mx (%max-loc-in-dir p))))
         ((and (fx> (string-length f) 3)
               (string=? (substring f (fx- (string-length f) 3) (string-length f)) ".ss"))
          (lp (cdr files) (max mx (%count-lines p))))
         (else (lp (cdr files) mx)))))))

(def delta-strata-and-delimited-control-typed-json-contract-hardening-test
  (test-suite "ADR-0170 delta-strata & delimited-control typed JSON contract hardening"

    (test-case "REQ-JPROTO-71: canonical rc-opt-bool, rc-opt-finite-float, rc-opt-string"
      (let ((ht (hash ("ok_t" #t)
                      ("ok_f" #f)
                      ("str_false" "false")
                      ("str_no" "no")
                      ("int_one" 1)
                      ("flt_one" 1.0)
                      ("temp_ok" 0.7)
                      ("temp_zero" 0)
                      ("temp_neg" -0.1)
                      ("temp_hi" 2.5)
                      ("temp_nan" +nan.0)
                      ("temp_inf" +inf.0)
                      ("temp_ninf" -inf.0)
                      ("name_ok" "tree"))))
        ;; rc-opt-bool
        (check (rc-opt-bool ht "missing" #t) => #t)
        (check (rc-opt-bool ht "missing" #f) => #f)
        (check (rc-opt-bool ht "ok_t" #f) => #t)
        (check (rc-opt-bool ht "ok_f" #t) => #f)
        (check (rc-opt-bool ht "str_false" #f) => 'invalid)
        (check (rc-opt-bool ht "str_no" #f) => 'invalid)
        (check (rc-opt-bool ht "int_one" #f) => 'invalid)
        (check (rc-opt-bool "not-a-hash" "ok_t" #f) => 'invalid)
        ;; rc-opt-string
        (check (rc-opt-string ht "missing" "default") => "default")
        (check (rc-opt-string ht "name_ok" "x") => "tree")
        (check (rc-opt-string ht "ok_f" "tree") => 'invalid)
        (check (rc-opt-string ht "int_one" "tree") => 'invalid)
        (check (rc-opt-string '() "name_ok" "tree") => 'invalid)
        ;; rc-opt-finite-float
        (check (rc-opt-finite-float ht "missing" 0.0 0.0 2.0) => 0.0)
        (check (rc-opt-finite-float ht "temp_ok" 0.0 0.0 2.0) => 0.7)
        (check (rc-opt-finite-float ht "temp_zero" 0.5 0.0 2.0) => 0.0)
        (check (rc-opt-finite-float ht "temp_neg" 0.0 0.0 2.0) => 'invalid)
        (check (rc-opt-finite-float ht "temp_hi" 0.0 0.0 2.0) => 'invalid)
        (check (rc-opt-finite-float ht "temp_nan" 0.0 0.0 2.0) => 'invalid)
        (check (rc-opt-finite-float ht "temp_inf" 0.0 0.0 2.0) => 'invalid)
        (check (rc-opt-finite-float ht "temp_ninf" 0.0 0.0 2.0) => 'invalid)
        (check (rc-opt-finite-float ht "str_false" 0.0 0.0 2.0) => 'invalid)
        (check (rc-opt-finite-float ht "ok_f" 0.0 0.0 2.0) => 'invalid)
        ;; rc-opt-exact-int rejects JSON false & flonums
        (check (rc-opt-exact-int ht "ok_f" 42 0 100) => 'invalid)
        (check (rc-opt-exact-int ht "flt_one" 42 0 100) => 'invalid)))

    (test-case "REQ-JPROTO-72: microkernel-serving, async-microkernel-wave & epistemic-microkernel"
      (let* ((bank (make-gdn-cartridge-bank))
             (lc   (let-values (((ok? _c c) (new-lookahead-prefetch-coordinator 40 8 101 "ps-v1" "qwen4")))
                     (check ok? => #t)
                     c))
             (tbl  (make-empty-trap-syscall-table))
             (env  (let-values (((ok? _c e) (new-epistemic-microkernel-env 101 "ps-v1" "qwen4" "gemma4" bank lc tbl)))
                     (check ok? => #t)
                     e))
             (wt   (new-async-microkernel-wave-table env))
             (gw   (new-unified-serving-gateway wt))
             (bk   (new-i8mm-head-bank max-slots: 4 idle-ttl-ms: 60000))
             (gov  (new-head-bank-governor bank: bk))
             (lst  (make-unified-serving-http-listener
                     (make-completion-fifo-gate) gw bk gov #f 0 #f #f #f
                     0 0 0 0 0 0 0 0 0 0 0)))
        ;; 1) Auth-first 403 precedence before field 400 on /v1/serving/head-plan & /v1/serving/cache-gate
        (check (%status-of (lambda () (dispatch-unified-microkernel-serving-route
                                        gw "POST" "/v1/serving/head-plan"
                                        "{\"tenant_domain\":0,\"gpu_wave_us\":\"evil\"}")))
               => 403)
        (check (%status-of (lambda () (dispatch-unified-microkernel-serving-route
                                        gw "POST" "/v1/serving/cache-gate"
                                        "{\"owner_tenant\":101,\"req_tenant\":202,\"peak_phys_mb\":\"evil\"}")))
               => 403)
        ;; Valid tenant + malformed int/bool -> 400
        (check (%status-of (lambda () (dispatch-unified-microkernel-serving-route
                                        gw "POST" "/v1/serving/head-plan"
                                        "{\"tenant_domain\":101,\"gpu_wave_us\":\"evil\"}")))
               => 400)
        (check (%status-of (lambda () (dispatch-unified-microkernel-serving-route
                                        gw "POST" "/v1/serving/head-plan"
                                        "{\"tenant_domain\":101,\"n_reqs\":false}")))
               => 400)
        (check (%status-of (lambda () (dispatch-unified-microkernel-serving-route
                                        gw "POST" "/v1/serving/head-plan"
                                        "{\"tenant_domain\":101,\"audit_exact\":\"false\"}")))
               => 400)
        (check (%status-of (lambda () (dispatch-unified-microkernel-serving-route
                                        gw "POST" "/v1/serving/head-plan"
                                        "{\"tenant_domain\":101,\"n_reqs\":16}")))
               => 200)
        (check (%status-of (lambda () (dispatch-unified-microkernel-serving-route
                                        gw "POST" "/v1/serving/cache-gate"
                                        "{\"owner_tenant\":101,\"req_tenant\":101,\"native_only\":\"no\"}")))
               => 400)
        (check (%status-of (lambda () (dispatch-unified-microkernel-serving-route
                                        gw "POST" "/v1/serving/cache-gate"
                                        "{\"owner_tenant\":101,\"req_tenant\":101,\"peak_phys_mb\":320.0}")))
               => 400)
        (check (%status-of (lambda () (dispatch-unified-microkernel-serving-route
                                        gw "POST" "/v1/serving/cache-gate"
                                        "{\"owner_tenant\":101,\"req_tenant\":101}")))
               => 200)

        ;; 2) async-microkernel-wave: /reap & /plan-8d
        (check (%status-of (lambda () (dispatch-async-microkernel-route
                                        wt "POST" "/v1/microkernel/async/reap" "{\"now_tick\":\"evil\"}")))
               => 400)
        (check (%status-of (lambda () (dispatch-async-microkernel-route
                                        wt "POST" "/v1/microkernel/async/reap" "{\"now_tick\":false}")))
               => 400)
        (check (%status-of (lambda () (dispatch-async-microkernel-route
                                        wt "POST" "/v1/microkernel/async/reap" "{\"now_tick\":10.0}")))
               => 400)
        (check (%status-of (lambda () (dispatch-async-microkernel-route
                                        wt "POST" "/v1/microkernel/async/reap" "{\"now_tick\":10}")))
               => 200)
        (check (%status-of (lambda () (dispatch-async-microkernel-route
                                        wt "POST" "/v1/microkernel/async/plan-8d" "{\"req_k\":false}")))
               => 400)
        (check (%status-of (lambda () (dispatch-async-microkernel-route
                                        wt "POST" "/v1/microkernel/async/plan-8d" "{\"audit_exact\":\"false\"}")))
               => 400)
        (check (%status-of (lambda () (dispatch-async-microkernel-route
                                        wt "POST" "/v1/microkernel/async/plan-8d" "{\"pressure_level\":0}")))
               => 200)

        ;; 3) epistemic-microkernel: /governance-plan & /roi
        (check (%status-of (lambda () (dispatch-epistemic-microkernel-route
                                        env "POST" "/v1/microkernel/governance-plan" "{\"pressure_level\":false}")))
               => 400)
        (check (%status-of (lambda () (dispatch-epistemic-microkernel-route
                                        env "POST" "/v1/microkernel/governance-plan" "{\"lyapunov_contracting\":\"no\"}")))
               => 400)
        (check (%status-of (lambda () (dispatch-epistemic-microkernel-route
                                        env "POST" "/v1/microkernel/governance-plan" "{\"pressure_level\":0}")))
               => 200)
        (check (%status-of (lambda () (dispatch-epistemic-microkernel-route
                                        env "POST" "/v1/microkernel/roi" "{\"vocab_size\":0}")))
               => 400)
        (check (%status-of (lambda () (dispatch-epistemic-microkernel-route
                                        env "POST" "/v1/microkernel/roi" "{\"hidden_dim\":\"evil\"}")))
               => 400)
        (check (%status-of (lambda () (dispatch-epistemic-microkernel-route
                                        env "POST" "/v1/microkernel/roi" "{\"horizon_delta\":false}")))
               => 400)
        (check (%status-of (lambda () (dispatch-epistemic-microkernel-route
                                        env "POST" "/v1/microkernel/roi" "{\"vocab_size\":152064}")))
               => 200)

        ;; 4) unified-http-listener: head-bank /reap & /trim reject JSON false
        (check (%status-of (lambda () (handle-unified-serving-http-request
                                        lst "POST" "/v1/serving/head-bank/reap" "{\"ttl_ms\":false}")))
               => 400)
        (check (%status-of (lambda () (handle-unified-serving-http-request
                                        lst "POST" "/v1/serving/head-bank/reap" "{\"now_ms\":false}")))
               => 400)
        (check (%status-of (lambda () (handle-unified-serving-http-request
                                        lst "POST" "/v1/serving/head-bank/trim" "{\"target_bytes\":false}")))
               => 400)
        (check (%status-of (lambda () (handle-unified-serving-http-request
                                        lst "POST" "/v1/serving/head-bank/reap" "{\"ttl_ms\":5000,\"now_ms\":10000}")))
               => 200)))

    (test-case "REQ-JPROTO-73 & 74: lookahead, traps, cartridge, wavefront, rest & timelines"
      (let ((tbl  (make-empty-trap-syscall-table))
            (bank (make-gdn-cartridge-bank))
            (cp   (make-delta-strata-control-plane))
            (tl   (make-policy-bound-timeline)))
        ;; Lookahead: previously unvalidated layer_compute_us & ep_xfer_us + float/false
        (let ((r1 (dispatch-lookahead-route-with-callbacks
                    (lambda () (hash)) (lambda () (hash))
                    "POST" "/v1/lookahead/slack-plan" "{\"layer_compute_us\":\"evil\"}"))
              (r2 (dispatch-lookahead-route-with-callbacks
                    (lambda () (hash)) (lambda () (hash))
                    "POST" "/v1/lookahead/slack-plan" "{\"ep_xfer_us\":false}"))
              (r3 (dispatch-lookahead-route-with-callbacks
                    (lambda () (hash)) (lambda () (hash))
                    "POST" "/v1/lookahead/slack-plan" "{\"probe_us\":1800.0}"))
              (r4 (dispatch-lookahead-route-with-callbacks
                    (lambda () (hash)) (lambda () (hash))
                    "POST" "/v1/lookahead/slack-plan" "{\"layer_compute_us\":4459,\"ep_xfer_us\":6400}")))
          (check (cadr r1) => 400)
          (check (cadr r2) => 400)
          (check (cadr r3) => 400)
          (check (cadr r4) => 200))

        ;; Traps: /reap & /tax-savings (previously unvalidated baseline_json_bytes, reprefill, n_layers)
        (check (%status-of (lambda () (dispatch-trap-syscall-route
                                        tbl "POST" "/v1/traps/reap" "{\"now_tick\":\"evil\"}")))
               => 400)
        (check (%status-of (lambda () (dispatch-trap-syscall-route
                                        tbl "POST" "/v1/traps/reap" "{\"now_tick\":false}")))
               => 400)
        (check (%status-of (lambda () (dispatch-trap-syscall-route
                                        tbl "POST" "/v1/traps/tax-savings"
                                        "{\"n_thoughts\":4,\"d_src\":2048,\"d_dst\":2048,\"rank\":16,\"baseline_json_bytes\":\"evil\"}")))
               => 400)
        (check (%status-of (lambda () (dispatch-trap-syscall-route
                                        tbl "POST" "/v1/traps/tax-savings"
                                        "{\"n_thoughts\":4,\"d_src\":2048,\"d_dst\":2048,\"rank\":16,\"baseline_reprefill_tokens\":false}")))
               => 400)
        (check (%status-of (lambda () (dispatch-trap-syscall-route
                                        tbl "POST" "/v1/traps/tax-savings"
                                        "{\"n_thoughts\":4,\"d_src\":2048,\"d_dst\":2048,\"rank\":16,\"n_layers\":0}")))
               => 400)
        (check (%status-of (lambda () (dispatch-trap-syscall-route
                                        tbl "POST" "/v1/traps/tax-savings"
                                        "{\"n_thoughts\":4,\"d_src\":2048,\"d_dst\":2048,\"rank\":16,\"n_layers\":40}")))
               => 200)

        ;; Cartridge compose: strategy=false rejected (not coerced to 'tree)
        (check (%status-of (lambda () (dispatch-gdn-cartridge-route
                                        bank "POST" "/v1/cartridges/compose"
                                        "{\"module_ids\":[\"a\"],\"domain_tag\":101,\"policy_seal\":\"p\",\"strategy\":false}")))
               => 400)

        ;; Wavefront subspace-plan: branch_cands=false and deny_ids=false rejected
        (check (%status-of (lambda () (dispatch-subspace-wavefront-route
                                        "POST" "/v1/wavefront/subspace-plan"
                                        "{\"vocab_size\":1024,\"hidden_dim\":256,\"branch_cands\":false}")))
               => 400)
        (check (%status-of (lambda () (dispatch-subspace-wavefront-route
                                        "POST" "/v1/wavefront/subspace-plan"
                                        "{\"vocab_size\":1024,\"hidden_dim\":256,\"syntax_ids\":[1,2],\"deny_ids\":false}")))
               => 400)

        ;; Adapters rest.ss: inexact float domain_tag/gpu_fence_epoch & malformed optional fields rejected
        (check (%status-of (lambda () (dispatch-delta-strata-route
                                        cp "POST" "/v1/adapters/load"
                                        "{\"path\":\"/tmp/x\",\"bundle_id\":\"b\",\"domain_tag\":101.0}")))
               => 400)
        (check (%status-of (lambda () (dispatch-delta-strata-route
                                        cp "POST" "/v1/adapters/load"
                                        "{\"path\":\"/tmp/x\",\"bundle_id\":\"b\",\"domain_tag\":101,\"per_layer_norm_cap_bps\":\"bad\"}")))
               => 400)
        (check (%status-of (lambda () (dispatch-delta-strata-route
                                        cp "POST" "/v1/adapters/reclaim"
                                        "{\"gpu_fence_epoch\":1.0}")))
               => 400)

        ;; Timelines: idwr_cut_seal=false & truthy-string allow_cross_policy/materialize rejected
        (check (%status-of (lambda () (dispatch-policy-timeline-route
                                        tl cp "POST" "/v1/timelines/record"
                                        "{\"session_id\":\"s\",\"cursor_tok\":1,\"model\":\"m\",\"domain_tag\":101,\"idwr_cut_seal\":false}")))
               => 400)
        (check (%status-of (lambda () (dispatch-policy-timeline-route
                                        tl cp "POST" "/v1/timelines/rewind"
                                        "{\"session_id\":\"s\",\"target_turn\":0,\"domain_tag\":101,\"allow_cross_policy\":\"false\"}")))
               => 400)
        (check (%status-of (lambda () (dispatch-policy-timeline-route
                                        tl cp "POST" "/v1/timelines/merge"
                                        "{\"target_session\":\"t\",\"left_session\":\"l\",\"right_session\":\"r\",\"domain_tag\":101,\"materialize\":\"no\"}")))
               => 400)))

    (test-case "REQ-JPROTO-75: static hygiene gate on delta-strata, http-sse & line budgets"
      (let* ((sse-txt (%read-text "server/http-plane/features/delimited-gateway/http-sse.ss"))
             (ds-files '("server/http-plane/features/microkernel-gateway/microkernel-serving.ss"
                         "server/http-plane/features/microkernel-gateway/async-microkernel-wave.ss"
                         "server/http-plane/features/microkernel-gateway/epistemic-microkernel.ss"
                         "server/http-plane/features/microkernel-gateway/lookahead-http.ss"
                         "server/http-plane/features/microkernel-gateway/trap-syscall.ss"
                         "server/http-plane/features/microkernel-gateway/unified-http-listener.ss"
                         "server/http-plane/features/microkernel-gateway/cartridge-plane.ss"
                         "server/http-plane/features/microkernel-gateway/subspace-wavefront.ss"
                         "server/http-plane/features/microkernel-gateway/rest.ss"
                         "server/http-plane/features/microkernel-gateway/timeline-binding.ss"))
             (unchecked-cnt
               (let lp ((fs ds-files) (acc 0))
                 (if (null? fs)
                   acc
                   (let ((txt (%read-text (car fs))))
                     (lp (cdr fs)
                         (if (%str-has? txt "(or (hash-get j ") (fx+ acc 1) acc))))))
             (build-loc (%count-lines "build.ss"))
             (max-res (%max-loc-in-dir "runtime/residency"))
             (max-srv (%max-loc-in-dir "server")))
        (check (not (%str-has? sse-txt "(def (%json-float")) => #t)
        (check (%str-has? sse-txt "rc-opt-finite-float") => #t)
        (check (%str-has? sse-txt "invalid-temperature") => #t)
        (check unchecked-cnt => 0)
        (check (<= build-loc 60) => #t)
        (check (< max-res 800) => #t)
        (check (< max-srv 800) => #t)
        (displayln "ADR-0170-GATE | build_ss_loc=" build-loc
                   " | unchecked_delta_strata_or_hash_get=" unchecked-cnt
                   " | max_res=" max-res
                   " | max_srv=" max-srv)))))
