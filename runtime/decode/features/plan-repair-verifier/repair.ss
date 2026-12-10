;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Contextual BPE Bitset Repair & Receipt Builder
;;; (`runtime/decode/features/plan-repair-verifier/repair.ss`).
;;;
;;; Delegates ALL semantic tool-plan contract parsing, validation, and contextual
;;; digit-rule planning to `:tao3k/kontinuum/compiler/contract-decoder/plan-validator`
;;; and owns vocab-bitset masking and repair receipt synthesis.

(import :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/compiler/contract-decoder/plan-validator
        "./types.ss")

(export (struct-out plan-contract)
        parse-plan-contract
        clause-boundary-piece?
        extract-quote-ids
        validate-plan-text
        apply-repair-bans!
        build-digit-token-table
        make-contextual-rule
        compute-contextual-banned-digits
        apply-contextual-digit-mask!
        build-repair-receipt-obj
        make-plan-repair-iface)

(def (apply-repair-bans! (tok : :t) (bs : :t) (ban-strings :~ (list-of? string?) :- :list))
  => :fixnum
  (let ((total 0))
    (for-each
      (lambda ((s :- :string))
        (when (fx> (string-length s) 0)
          (set! total (fx+ total (c-kont-tok-filter-bitset-ban-substr tok bs s)))))
      ban-strings)
    total))

;;; One-time boot index:
;;;   - Slots 0..9   -> all vocab token IDs whose decoded piece begins with ASCII digit 0..9
;;;                     (optionally after a single space), for negative digit bans.
;;;   - Slot 10      -> non-numeric currency/escape/quote prefixes (`$`, `\`, `"`).
;;;   - Slots 11..20 -> exact single-character ASCII digit tokens `"0".."9"` (`11 + d`),
;;;                     for sound positive allowlist masks.
(def (%ascii-digit? (c : :char)) => :boolean
  (and (char>=? c #\0) (char<=? c #\9)))

(def (build-digit-token-table (tok : :t) (vocab-size : :fixnum))
  => :vector
  (let ((tbl (make-vector 21 '())))
    (let lp ((id 0 :- :fixnum))
      (when (fx< id vocab-size)
        (let* ((piece (c-kont-tok-decode-piece tok id))
               (len (string-length piece)))
          (when (fx> len 0)
            (let* ((c0 (string-ref piece 0))
                   (ch (cond
                        ((or (%ascii-digit? c0) (char=? c0 #\$) (char=? c0 #\\) (char=? c0 #\")) c0)
                        ((and (char=? c0 #\space) (fx> len 1)
                              (let ((c1 (string-ref piece 1)))
                                (or (%ascii-digit? c1) (char=? c1 #\$) (char=? c1 #\\) (char=? c1 #\"))))
                         (string-ref piece 1))
                        (else #f))))
              (when ch
                (let ((slot (if (%ascii-digit? ch) (fx- (char->integer ch) 48) 10)))
                  (vector-set! tbl slot (cons id (vector-ref tbl slot)))))
              (when (and (fx= len 1) (%ascii-digit? c0))
                (let ((exact-slot (fx+ 11 (fx- (char->integer c0) 48))))
                  (vector-set! tbl exact-slot (cons id (vector-ref tbl exact-slot))))))))
        (lp (fx+ id 1))))
    tbl))

(def (apply-contextual-digit-mask! (step-bs : :t)
                                   (base-bs :? :t)
                                   (digit-table : :vector)
                                   (mask-spec : :list))
  => :t
  (if (and (pair? mask-spec) (eq? (car mask-spec) 'allow))
    (begin
      (emmu-bitset-clear-all! step-bs)
      (for-each
        (lambda ((d :- :fixnum))
          (for-each
            (lambda ((id :- :fixnum)) (emmu-bitset-allow! step-bs id))
            (vector-ref digit-table (fx+ 11 d))))
        (cdr mask-spec))
      (when base-bs
        (emmu-bitset-intersect! step-bs step-bs base-bs)))
    (let ((banned-digits (if (and (pair? mask-spec) (eq? (car mask-spec) 'ban))
                           (cdr mask-spec)
                           mask-spec)))
      (emmu-bitset-set-all! step-bs)
      (when base-bs
        (emmu-bitset-intersect! step-bs step-bs base-bs))
      (for-each
        (lambda ((d :- :fixnum))
          (for-each
            (lambda ((id :- :fixnum)) (emmu-bitset-ban! step-bs id))
            (vector-ref digit-table d)))
        banned-digits)))
  step-bs)

(def (%round2 (x : :real))
  => :flonum
  (/ (round (* (exact->inexact x) 100.0)) 100.0))

(def (build-repair-receipt-obj (info : :list))
  (let* ((accepted? (cdr (assq 'accepted? info)))
         (repairs (cdr (assq 'repairs info)))
         (ckpt-step (cdr (assq 'ckpt-step info)))
         (prefix-str (cdr (assq 'prefix-preserved info)))
         (suffix-str (cdr (assq 'repaired-suffix info)))
         (violations (cdr (assq 'violations info)))
         (plen (cdr (assq 'plen info)))
         (rec-toks (cdr (assq 'recompute-toks info)))
         (n-gen (cdr (assq 'n-gen info)))
         (cow-copy (cdr (assq 'cow-copy-blocks info)))
         (check-ms (cdr (assq 'check-ms info)))
         (restore-ms (cdr (assq 'restore-ms info)))
         (recompute-ms (cdr (assq 'recompute-ms info)))
         (release-ms (cdr (assq 'release-ms info)))
         (sse-tx-pair (assq 'sse-transactional info))
         (sse-tx? (and sse-tx-pair (cdr sse-tx-pair) #t))
         (sse-disc-pair (assq 'sse-discarded-tokens info))
         (sse-disc (if sse-disc-pair (cdr sse-disc-pair) 0))
         (finv-pair (assq 'fact-invalidations info))
         (finv-cnt (if finv-pair (cdr finv-pair) 0))
         (extw-pair (assq 'external-writes-preserved info))
         (extw-cnt (if extw-pair (cdr extw-pair) 0))
         (cut-pair (assq 'cut-policy info))
         (cut-pol (if (and cut-pair (symbol? (cdr cut-pair))) (symbol->string (cdr cut-pair)) "keep"))
         (keep-pol? (string=? cut-pol "keep"))
         (saved-resubmit (if (and keep-pol? (fx> repairs 0)) (fxmax 0 (fx+ plen ckpt-step)) 0))
         (saved-prefix (if (and keep-pol? (fx> repairs 0)) ckpt-step 0))
         (v-objs (map (lambda (v)
                        (hash ("rule" (cdr (assq 'rule v)))
                              ("offending" (cdr (assq 'offending v)))
                              ("rollback_to_step" (cdr (assq 'rollback-step v)))))
                      violations)))
    (hash ("accepted" accepted?)
          ("repairs_executed" repairs)
          ("cut_policy" cut-pol)
          ("checkpoint_step" ckpt-step)
          ("validated_prefix_preserved" prefix-str)
          ("repaired_suffix" suffix-str)
          ("violations_caught" v-objs)
          ("prompt_tokens" plen)
          ("completion_tokens" n-gen)
          ("tokens_recomputed" rec-toks)
          ("tokens_saved_vs_resubmit" saved-resubmit)
          ("tokens_saved_vs_prefix_cache" saved-prefix)
          ("cow_copy_blocks" cow-copy)
          ("sse_transactional" sse-tx?)
          ("sse_discarded_tokens" sse-disc)
          ("fact_invalidations" finv-cnt)
          ("external_writes_preserved" extw-cnt)
          ("cost_ms" (hash ("check" (%round2 check-ms))
                           ("restore" (%round2 restore-ms))
                           ("recompute" (%round2 recompute-ms))
                           ("release" (%round2 release-ms))))
          ("external_write_policy"
           "inference_rollback_only_external_writes_require_idempotent_receipts"))))

;; Concrete `:std/interface` implementation for `PlanRepairIface`.
(defstruct plan-repair-adapter () final: #t)

(defmethod {apply-bans! plan-repair-adapter}
  (lambda (_self (tok : :t) (bs : :t) (ban-strings : :list))
    (apply-repair-bans! tok bs ban-strings)))

(defmethod {build-digit-table plan-repair-adapter}
  (lambda (_self (tok : :t) (vocab-size : :fixnum))
    (build-digit-token-table tok vocab-size)))

(defmethod {apply-contextual-digit-mask! plan-repair-adapter}
  (lambda (_self (step-bs : :t) (base-bs :? :t) (digit-table : :vector) (mask-spec : :list))
    (apply-contextual-digit-mask! step-bs base-bs digit-table mask-spec)))

(defmethod {build-receipt-obj plan-repair-adapter}
  (lambda (_self (info : :list))
    (build-repair-receipt-obj info)))

(def (make-plan-repair-iface)
  (PlanRepairIface (make-plan-repair-adapter)))
