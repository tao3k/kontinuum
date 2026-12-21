;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Feature:   LrStructuralZeroDramEngine (`(decode +structural-grammar)`)
;;;
;;; Platform-agnostic `gerbil-parser` streaming LR(1) structural zero-DRAM
;;; engine (`StructuralGrammarOracleIface`), exact BPE roundtrip verification,
;;; preloaded turn-boundary `AspMarlinStructuralProjection` (`0` hot-path IPC,
;;; `0` full-vocab scans, `<= 50 us` cached step), 6-guard unified incremental
;;; CST R0 verifier, and canonical cross-campaign flush ordering.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO serving-layer imports, ZERO `Any`,
;;; ZERO raw mutex locks.

(import :std/interface
        :std/sync/atomic
        :clan/poo/object
        (only-in :gerbil-parser/src/runtime/lr-parser
                 lr-initial-checkpoint
                 lr-checkpoint?
                 lr-checkpoint-state
                 lr-checkpoint-feed)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/reasoning/temporal-causality/bitemporal-cone-eval
        (only-in :tao3k/kontinuum/std/contracts/execution-platform-port-capability
                 active-execution-platform)
        "types.ss"
        "registry.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s) (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export
  ;; Closure & turn-overlay interface adapters
  make-closure-bpe-codec-iface
  (struct-out asp-marlin-turn-overlay)
  make-asp-marlin-turn-overlay-iface
  ;; Exact BPE roundtrip guard
  verify-bpe-roundtrip-forced-chain
  ;; Persistent `lr-checkpoint` streaming oracle (`StructuralGrammarOracleIface`)
  (struct-out lr-structural-oracle)
  make-lr-structural-oracle-iface
  lr-structural-oracle-state
  lr-structural-oracle-accepted?
  lr-structural-oracle-digest
  lr-structural-oracle-stage
  lr-structural-oracle-fork
  lr-structural-oracle-advance-lexeme!
  lr-structural-oracle-probe-soft-forced-span!
  lr-structural-oracle-probe-strict-closed-set!
  lr-structural-oracle-pass0-seeds
  lr-structural-oracle-last-step-us
  ;; 6-Guard unified incremental CST R0 reuse verifier
  (struct-out cst-r0-reuse-receipt)
  (struct-out cst-r0-reuse-verdict)
  verify-six-guard-cst-r0-reuse
  ;; Canonical cross-campaign flush ordering
  (struct-out canonical-flush-stage)
  (struct-out canonical-flush-plan)
  compute-canonical-flush-plan
  verify-canonical-flush-order
  ;; Telemetry & POO descriptor
  default-lr-structural-telemetry-sink
  lr-structural-telemetry-snapshot
  reset-lr-structural-telemetry!
  LrStructuralZeroDramEngine. structural-grammar-engine-fault-count reset-structural-grammar-engine-fault-count!)
(def *structural-grammar-engine-fault-count* (make-atomic-fxbox 0)) (def (structural-grammar-engine-fault-count) => :fixnum (atomic-fxbox-ref *structural-grammar-engine-fault-count* (memory-order acquire))) (def (reset-structural-grammar-engine-fault-count!) => :void (atomic-fxbox-set! *structural-grammar-engine-fault-count* 0 (memory-order release)) (void)) (def (%structural-grammar-engine-record-fault-empty-str! _e) => :string (atomic-fxbox-fetch-add! *structural-grammar-engine-fault-count* 1 (memory-order relaxed)) "")
;; ============================================================================
;; 1. 128B `still` Telemetry Sink
;; ============================================================================

;; Slots:
;;   0=r1-hard-forced-tokens    1=r1-soft-probes
;;   2=pass0-seeds-emitted      3=bpe-roundtrip-rejects
;;   4=r0-six-guard-admits      5=r0-six-guard-rejects
;;   6=hot-path-ipc-calls       7=full-vocab-scans
;;   8=cached-lr-step-max-us    9=persistent-forks
(def default-lr-structural-telemetry-sink
  (make-still-telemetry-sink
    10
    '(lr-r1-hard-forced-tokens
      lr-r1-soft-probes
      lr-pass0-seeds-emitted
      lr-bpe-roundtrip-rejects
      lr-r0-six-guard-admits
      lr-r0-six-guard-rejects
      lr-hot-path-ipc-calls
      lr-full-vocab-scans
      lr-cached-step-max-us
      lr-persistent-forks)))

(def (%lrs-rec! (slot : :fixnum) (delta : :fixnum)) => :void
  (telemetry-sink-record-slot! default-lr-structural-telemetry-sink slot delta)
  (void))

(def (lr-structural-telemetry-snapshot) => :list
  (let ((rd (lambda ((i : :fixnum)) => :fixnum
              (let-values (((_c sum _m _l)
                            (telemetry-sink-read-slot default-lr-structural-telemetry-sink i)))
                (:- sum :fixnum))))
        (rm (lambda ((i : :fixnum)) => :fixnum
              (let-values (((_c _s mx _l)
                            (telemetry-sink-read-slot default-lr-structural-telemetry-sink i)))
                (:- mx :fixnum)))))
    `((r1-hard-forced-tokens . ,(rd 0))
      (r1-soft-probes        . ,(rd 1))
      (pass0-seeds-emitted   . ,(rd 2))
      (bpe-roundtrip-rejects . ,(rd 3))
      (r0-six-guard-admits   . ,(rd 4))
      (r0-six-guard-rejects  . ,(rd 5))
      (hot-path-ipc-calls    . ,(rd 6))
      (full-vocab-scans      . ,(rd 7))
      (cached-step-max-us    . ,(rm 8))
      (persistent-forks      . ,(rd 9)))))

(def (reset-lr-structural-telemetry!) => :void
  (telemetry-sink-reset! default-lr-structural-telemetry-sink)
  (void))

(def (%now-us) => :fixnum
  (:- (inexact->exact (truncate (fl* (host-clock-now-s) 1000000.0))) :fixnum))

;; ============================================================================
;; 2. Concrete Interface Implementations (BPE Codec & Immutable Turn Overlay)
;; ============================================================================

(defstruct closure-bpe-codec
  ((encode-fn : :procedure)
   (decode-fn : :procedure))
  final: #t)

(def (%cbc-encode (self : closure-bpe-codec) (text : :string))
  ((closure-bpe-codec-encode-fn self) text))

(def (%cbc-decode (self : closure-bpe-codec) (toks : :list))
  ((closure-bpe-codec-decode-fn self) toks))

(implement BpeCodecIface closure-bpe-codec
  (encode-text   %cbc-encode)
  (decode-tokens %cbc-decode))

(def (make-closure-bpe-codec-iface (encode-fn : :procedure) (decode-fn : :procedure))
  (BpeCodecIface (make-closure-bpe-codec encode-fn decode-fn)))

(defstruct asp-marlin-turn-overlay
  ((scope-symbols-tbl : :t)
   (asp-generation    : :fixnum)
   (knowledge-time    : :fixnum)
   (world-ep          : :fixnum)
   (policy-ep         : :fixnum)
   (dirty-cones-tbl   : :t)
   (tainted-cones-tbl : :t)
   (events-tbl        : :t))
  final: #t)

(def (%amo-frontier (self : asp-marlin-turn-overlay) (scope-key : :string)) => :list
  (let ((tbl (asp-marlin-turn-overlay-scope-symbols-tbl self)))
    (if (hash-table? tbl)
      (let ((hit (or (hash-get tbl scope-key) (hash-get tbl "default"))))
        (if (list? hit) hit '()))
      '())))

(def (%amo-asp-gen (self : asp-marlin-turn-overlay)) => :fixnum
  (asp-marlin-turn-overlay-asp-generation self))

(def (%amo-kt (self : asp-marlin-turn-overlay)) => :fixnum
  (asp-marlin-turn-overlay-knowledge-time self))

(def (%amo-world-ep (self : asp-marlin-turn-overlay)) => :fixnum
  (asp-marlin-turn-overlay-world-ep self))

(def (%amo-policy-ep (self : asp-marlin-turn-overlay)) => :fixnum
  (asp-marlin-turn-overlay-policy-ep self))

(def (%amo-cone-clean? (self : asp-marlin-turn-overlay) (cone-id : :string)) => :boolean
  (let ((tbl (asp-marlin-turn-overlay-dirty-cones-tbl self)))
    (not (and (hash-table? tbl) (hash-get tbl cone-id) #t))))

(def (%amo-taint-clean? (self : asp-marlin-turn-overlay) (cone-id : :string)) => :boolean
  (let ((tbl (asp-marlin-turn-overlay-tainted-cones-tbl self)))
    (not (and (hash-table? tbl) (hash-get tbl cone-id) #t))))

(def (%amo-events (self : asp-marlin-turn-overlay) (cone-id : :string)) => :list
  (let ((tbl (asp-marlin-turn-overlay-events-tbl self)))
    (if (hash-table? tbl)
      (let ((hit (hash-get tbl cone-id)))
        (if (list? hit) hit '()))
      '())))

(implement AspMarlinSnapshotIface asp-marlin-turn-overlay
  (scoped-symbol-frontier %amo-frontier)
  (current-asp-generation %amo-asp-gen)
  (latest-knowledge-time  %amo-kt)
  (world-epoch            %amo-world-ep)
  (policy-epoch           %amo-policy-ep)
  (cone-clean?            %amo-cone-clean?)
  (taint-clean?           %amo-taint-clean?)
  (invalidating-events    %amo-events))

(def (make-asp-marlin-turn-overlay-iface
       (scope-symbols-alist : :list := '())
       (asp-generation : :fixnum := 1)
       (knowledge-time : :fixnum := 100)
       (world-ep : :fixnum := 1)
       (policy-ep : :fixnum := 1)
       (dirty-cones : :list := '())
       (tainted-cones : :list := '())
       (events-alist : :list := '()))
  (let ((stbl (make-hash-table))
        (dtbl (make-hash-table))
        (ttbl (make-hash-table))
        (etbl (make-hash-table)))
    (for-each (lambda (p) (when (pair? p) (hash-put! stbl (car p) (cdr p)))) scope-symbols-alist)
    (for-each (lambda (c) (when (string? c) (hash-put! dtbl c #t))) dirty-cones)
    (for-each (lambda (c) (when (string? c) (hash-put! ttbl c #t))) tainted-cones)
    (for-each (lambda (p) (when (pair? p) (hash-put! etbl (car p) (cdr p)))) events-alist)
    (AspMarlinSnapshotIface
      (make-asp-marlin-turn-overlay
        stbl asp-generation knowledge-time world-ep policy-ep dtbl ttbl etbl))))

;; ============================================================================
;; 3. Exact BPE Roundtrip Guard (`decode(encode(S)) == S`)
;; ============================================================================

(def (verify-bpe-roundtrip-forced-chain (literal-text : :string) bpe-codec) => :list
  (if (or (fx<= (string-length literal-text) 0) (not (BpeCodecIface? bpe-codec)))
    '()
    (:- (with-catch
          (lambda (_e)
            (%lrs-rec! 3 1)
            '())
          (lambda ()
            (let ((toks (BpeCodecIface-encode-text bpe-codec literal-text)))
              (if (and (list? toks) (pair? toks)
                       (let lp ((xs toks))
                         (cond
                           ((null? xs) #t)
                           ((and (fixnum? (car xs)) (fx>= (car xs) 0)) (lp (cdr xs)))
                           (else #f))))
                (let ((decoded (BpeCodecIface-decode-tokens bpe-codec toks)))
                  (if (and (string? decoded) (string=? decoded literal-text))
                    toks
                    (begin
                      (%lrs-rec! 3 1)
                      '())))
                (begin
                  (%lrs-rec! 3 1)
                  '())))))
        :list)))

;; ============================================================================
;; 4. Persistent `lr-checkpoint` Streaming Oracle (`StructuralGrammarOracleIface`)
;; ============================================================================

(def (%word-char? (c : :char)) => :boolean
  (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_)))

(def (%join-forced-literals (lits : :list)) => :string
  (if (null? lits)
    ""
    (let lp ((rest (cdr lits)) (acc (:- (car lits) :string) :- :string)) => :string
      (if (null? rest)
        acc
        (let* ((nxt  (:- (car rest) :string))
               (an   (string-length acc))
               (nn   (string-length nxt))
               (sep  (if (and (fx> an 0) (fx> nn 0)
                              (%word-char? (string-ref acc (fx- an 1)))
                              (%word-char? (string-ref nxt 0)))
                       " "
                       "")))
          (lp (cdr rest) (string-append acc sep nxt)))))))

(def (%list->s32vector (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((r xs) (i 0))
      (when (pair? r)
        (s32vector-set! v i (:- (car r) :fixnum))
        (lp (cdr r) (fx+ i 1))))
    v))

(def (%dedup-fixnums (xs : :list) (limit : :fixnum)) => :list
  (let lp ((rest xs) (seen '() :- :list) (cnt 0 :- :fixnum)) => :list
    (if (or (null? rest) (fx>= cnt limit))
      (reverse seen)
      (let ((x (:- (car rest) :fixnum)))
        (if (memv x seen)
          (lp (cdr rest) seen cnt)
          (lp (cdr rest) (cons x seen) (fx+ cnt 1)))))))

(def (%extract-deterministic-literal-chain (snap : grammar-turn-snapshot) cp0 (max-steps : :fixnum)) => :list
  (let ((entry (grammar-turn-snapshot-entry snap)))
    (let lp ((cp cp0) (steps 0 :- :fixnum) (acc '() :- :list)) => :list
      (if (or (fx>= steps max-steps) (not (lr-checkpoint? cp)))
        (reverse acc)
        (let* ((sid (lr-checkpoint-state cp))
               (exp (grammar-snapshot-state-expectation snap sid))
               (lit (and (lr-state-expectation? exp)
                         (lr-state-expectation-forced-literal (:- exp lr-state-expectation)))))
          (if (not (and (string? lit) (fx> (string-length lit) 0)))
            (reverse acc)
            (let ((toks (lex-source-with-grammar-entry entry lit)))
              (if (not (and (pair? toks) (null? (cdr toks))))
                (reverse acc)
                (let-values (((st next-cp)
                              (with-catch (lambda (_e) (values 'error #f))
                                          (lambda () (lr-checkpoint-feed cp (car toks))))))
                  (if (and (eq? st 'checkpoint) (lr-checkpoint? next-cp))
                    (lp next-cp (fx+ steps 1) (cons lit acc))
                    (reverse (cons lit acc))))))))))))

(defstruct lr-structural-oracle
  ((snapshot        : grammar-turn-snapshot)
   (checkpoint      : :t)
   (bpe-codec       : :t)
   (asp-overlay-opt : :t)
   (scope-key       : :string)
   (forced-cache    : :t)
   (soft-cache      : :t)
   (max-chain-steps : :fixnum)
   (pending-text    : :string)
   (last-step-us-af : :t))
  final: #t)

(def (%lso-compute-forced-vec (o : lr-structural-oracle) (sid : :fixnum)) => :s32vector
  (let ((hit (hash-get (lr-structural-oracle-forced-cache o) sid)))
    (if (s32vector? hit)
      (:- hit :s32vector)
      (let* ((lits (:- (%extract-deterministic-literal-chain
                         (lr-structural-oracle-snapshot o)
                         (lr-structural-oracle-checkpoint o)
                         (lr-structural-oracle-max-chain-steps o))
                       :list))
             (joined (%join-forced-literals lits))
             (toks   (if (fx> (string-length joined) 0)
                       (verify-bpe-roundtrip-forced-chain joined (lr-structural-oracle-bpe-codec o))
                       '()))
             (vec    (%list->s32vector toks)))
        (hash-put! (lr-structural-oracle-forced-cache o) sid vec)
        vec))))

(def (%lso-compute-soft-vec (o : lr-structural-oracle) (sid : :fixnum)) => :s32vector
  (let ((hit (hash-get (lr-structural-oracle-soft-cache o) sid)))
    (if (s32vector? hit)
      (:- hit :s32vector)
      (let* ((exp    (grammar-snapshot-state-expectation (lr-structural-oracle-snapshot o) sid))
             (lits   (if (lr-state-expectation? exp)
                       (lr-state-expectation-literals (:- exp lr-state-expectation))
                       '()))
             (kinds  (if (lr-state-expectation? exp)
                       (lr-state-expectation-token-kinds (:- exp lr-state-expectation))
                       '()))
             (want-id? (or (memq 'identifier kinds) (memq 'ident kinds)))
             (asp-syms (if (and want-id? (AspMarlinSnapshotIface? (lr-structural-oracle-asp-overlay-opt o)))
                         (AspMarlinSnapshotIface-scoped-symbol-frontier
                           (lr-structural-oracle-asp-overlay-opt o)
                           (lr-structural-oracle-scope-key o))
                         '()))
             (cands  (append lits asp-syms))
             (codec  (lr-structural-oracle-bpe-codec o))
             (toks-rev
               (let lp ((xs cands) (acc '()) (seen-cnt 0))
                 (if (or (null? xs) (fx>= seen-cnt 24))
                   acc
                   (let ((s (car xs)))
                     (if (and (string? s) (fx> (string-length s) 0))
                       (let ((enc (%lso-safe-encode codec s)))
                         (if (and (list? enc) (pair? enc) (fixnum? (car enc)) (fx>= (car enc) 0))
                           (lp (cdr xs) (cons (car enc) acc) (fx+ seen-cnt 1))
                           (lp (cdr xs) acc seen-cnt)))
                       (lp (cdr xs) acc seen-cnt))))))
             (uniq (%dedup-fixnums (reverse toks-rev) 16))
             (vec  (%list->s32vector uniq)))
        (hash-put! (lr-structural-oracle-soft-cache o) sid vec)
        vec))))

(def (%lso-safe-encode codec (s : :string))
  (with-catch
    (lambda (e) (display "[structural-grammar] BPE encode-text error: " (host-console-error-port)) (display-exception e (host-console-error-port)) '())
    (lambda () (BpeCodecIface-encode-text codec s))))

(def (%str-prefix? (pfx : :string) (s : :string)) => :boolean
  (let ((pn (string-length pfx)) (sn (string-length s)))
    (and (fx<= pn sn)
         (let lp ((i 0)) => :boolean
           (or (fx>= i pn) (and (char=? (string-ref pfx i) (string-ref s i)) (lp (fx+ i 1))))))))

(def (%string-lcp-list (strs : :list)) => :string
  (if (null? strs) ""
      (let* ((f (:- (car strs) :string)) (n0 (string-length f)))
        (let lp ((xs (cdr strs)) (best n0 :- :fixnum)) => :string
          (if (or (null? xs) (fx<= best 0))
            (substring f 0 (fxmax 0 best))
            (let* ((cur (:- (car xs) :string)) (lim (fxmin best (string-length cur))))
              (lp (cdr xs)
                  (let scan ((i 0 :- :fixnum)) => :fixnum
                    (if (and (fx< i lim) (char=? (string-ref f i) (string-ref cur i))) (scan (fx+ i 1)) i)))))))))

(def (%lso-pending-matching-literals (o : lr-structural-oracle))
  (let* ((sid   (lr-checkpoint-state (lr-structural-oracle-checkpoint o)))
         (exp   (grammar-snapshot-state-expectation (lr-structural-oracle-snapshot o) sid))
         (lits  (if (lr-state-expectation? exp) (lr-state-expectation-literals (:- exp lr-state-expectation)) '()))
         (kinds (if (lr-state-expectation? exp) (lr-state-expectation-token-kinds (:- exp lr-state-expectation)) '()))
         (cl?   (and (lr-state-expectation? exp) (null? kinds) (pair? lits)))
         (pend  (lr-structural-oracle-pending-text o))
         (plen  (string-length pend)))
    (if (fx= plen 0)
      (values lits cl?)
      (let lp ((xs lits) (acc '()))
        (if (null? xs) (values (reverse acc) cl?)
            (let ((s (car xs)))
              (lp (cdr xs) (if (and (string? s) (%str-prefix? pend s) (fx> (string-length s) plen))
                             (cons (substring s plen (string-length s)) acc) acc))))))))

(def (%lso-encode-closed-remainders (o : lr-structural-oracle) (rems : :list) (cap : :fixnum)) => :s32vector
  (let* ((codec (lr-structural-oracle-bpe-codec o))
         (enc1  (lambda (txt) (%lso-safe-encode codec txt)))
         (push  (lambda (enc acc) (if (and (list? enc) (pair? enc) (fixnum? (car enc)) (fx>= (car enc) 0)) (cons (car enc) acc) acc)))
         (toks  (let lp ((xs rems) (acc '()))
                  (if (null? xs) acc
                      (let ((s (car xs)))
                        (if (and (string? s) (fx> (string-length s) 0))
                          (let* ((len (string-length s))
                                 (a1  (push (enc1 s) acc))
                                 (a2  (if (and (fx>= len 2) (char=? (string-ref s (fx- len 1)) #\"))
                                        (push (enc1 (substring s 0 (fx- len 1))) a1) a1)))
                            (lp (cdr xs) a2))
                          (lp (cdr xs) acc)))))))
    (%list->s32vector (%dedup-fixnums (reverse toks) (fxmax 1 (fxmin 64 cap))))))

(def (%lso-probe-forced! (self : lr-structural-oracle) (_cur : :fixnum)
                         (out-s32 : :s32vector) (cap : :fixnum)) => :fixnum
  (using (o self :- lr-structural-oracle)
    (let ((t0 (%now-us)))
      (if (or (not (eq? (grammar-turn-snapshot-promotion-stage o.snapshot) 'r1-hard-certified))
              (not (lr-checkpoint? o.checkpoint)) (fx<= cap 0))
        0
        (let* ((v0  (if (fx= (string-length o.pending-text) 0)
                      (%lso-compute-forced-vec o (lr-checkpoint-state o.checkpoint)) '#s32()))
               (vec (if (fx> (s32vector-length v0) 0) v0
                        (let-values (((rems cl?) (%lso-pending-matching-literals o)))
                          (let ((lcp (if (and cl? (pair? rems)) (%string-lcp-list rems) "")))
                            (if (fx> (string-length lcp) 0)
                              (%list->s32vector (verify-bpe-roundtrip-forced-chain lcp o.bpe-codec)) '#s32())))))
               (take (fxmin (fxmin cap (s32vector-length out-s32)) (s32vector-length vec))))
          (do ((i 0 (fx+ i 1))) ((fx>= i take)) (s32vector-set! out-s32 i (s32vector-ref vec i)))
          (let ((dt (fxmax 0 (fx- (%now-us) t0))))
            (atomic-fxbox-set! o.last-step-us-af dt (memory-order release)) (%lrs-rec! 8 dt))
          (when (fx> take 0) (%lrs-rec! 0 take))
          take)))))

(def (%lso-probe-closed! (self : lr-structural-oracle) (_cur : :fixnum)
                         (out-s32 : :s32vector) (cap : :fixnum)) => :fixnum
  (using (o self :- lr-structural-oracle)
    (let ((t0 (%now-us)))
      (%lrs-rec! 1 1)
      (if (or (not (lr-checkpoint? o.checkpoint)) (fx<= cap 0))
        0
        (let* ((vec  (if (fx> (string-length o.pending-text) 0)
                       (let-values (((rems _cl?) (%lso-pending-matching-literals o)))
                         (%lso-encode-closed-remainders o rems cap))
                       (%lso-compute-soft-vec o (lr-checkpoint-state o.checkpoint))))
               (take (fxmin (fxmin cap (s32vector-length out-s32)) (s32vector-length vec))))
          (do ((i 0 (fx+ i 1))) ((fx>= i take)) (s32vector-set! out-s32 i (s32vector-ref vec i)))
          (let ((dt (fxmax 0 (fx- (%now-us) t0))))
            (atomic-fxbox-set! o.last-step-us-af dt (memory-order release)) (%lrs-rec! 8 dt))
          (when (fx> take 0) (%lrs-rec! 2 take))
          take)))))

(def (lr-structural-oracle-probe-soft-forced-span! (self : lr-structural-oracle)
                                                   (out-s32 : :s32vector)
                                                   (cap : :fixnum)) => :fixnum
  ;; `SG-5` + `SG-8d/e`: Soft-shadow speculative forced-chain probe (`0-ULP` GPU-verified,
  ;; NEVER hard-forced without target verification!). Preserves the `'r1-hard-certified`
  ;; firewall on `%lso-probe-forced!` while unlocking zero-draft-cost speculative skeletons
  ;; on `'r1-soft-shadow` KV-synthesized grammars.
  (using (o self :- lr-structural-oracle)
    (if (or (not (lr-checkpoint? o.checkpoint)) (fx<= cap 0))
      0
      (let* ((v0  (if (fx= (string-length o.pending-text) 0)
                    (%lso-compute-forced-vec o (lr-checkpoint-state o.checkpoint)) '#s32()))
             (vec (if (fx> (s32vector-length v0) 0) v0
                      (let-values (((rems cl?) (%lso-pending-matching-literals o)))
                        (let ((lcp (if (and cl? (pair? rems)) (%string-lcp-list rems) "")))
                          (if (fx> (string-length lcp) 0)
                            (%list->s32vector (verify-bpe-roundtrip-forced-chain lcp o.bpe-codec)) '#s32())))))
             (take (fxmin (fxmin cap (s32vector-length out-s32)) (s32vector-length vec))))
        (do ((i 0 (fx+ i 1))) ((fx>= i take)) (s32vector-set! out-s32 i (s32vector-ref vec i)))
        take))))

(def (lr-structural-oracle-probe-strict-closed-set! (self : lr-structural-oracle)
                                                    (out-s32 : :s32vector)
                                                    (cap : :fixnum)) => :fixnum
  (using (o self :- lr-structural-oracle)
    (if (or (not (lr-checkpoint? o.checkpoint)) (fx<= cap 0))
      0
      (let-values (((rems cl?) (%lso-pending-matching-literals o)))
        (if (or (not cl?) (null? rems))
          0
          (let* ((vec  (%lso-encode-closed-remainders o rems cap))
                 (take (fxmin (fxmin cap (s32vector-length out-s32)) (s32vector-length vec))))
            (do ((i 0 (fx+ i 1))) ((fx>= i take)) (s32vector-set! out-s32 i (s32vector-ref vec i)))
            take))))))

(def (lr-structural-oracle-advance-lexeme! (self : lr-structural-oracle) (text : :string)) => :boolean
  (using (o self :- lr-structural-oracle)
    (if (not (lr-checkpoint? o.checkpoint))
      #f
      (let* ((entry (grammar-turn-snapshot-entry o.snapshot))
             (toks  (lex-source-with-grammar-entry entry text)))
        (let lp ((cp o.checkpoint) (ts toks) (advanced? #f :- :boolean)) => :boolean
          (if (null? ts)
            (begin
              (set! o.checkpoint cp)
              advanced?)
            (let-values (((st next-cp)
                          (with-catch (lambda (_e) (values 'error #f))
                                      (lambda () (lr-checkpoint-feed cp (car ts))))))
              (cond
                ((and (eq? st 'checkpoint) (lr-checkpoint? next-cp))
                 (lp next-cp (cdr ts) #t))
                ((eq? st 'accept)
                 (set! o.checkpoint #f)
                 #t)
                (else
                 (set! o.checkpoint #f)
                 #f)))))))))

;; Maximal-munch streaming boundary split: never feed a trailing open-class
;; word/number/identifier fragment or an unclosed quoted string until a closing
;; delimiter arrives, preventing premature R1 truncation (e.g. `"2"` of `"250"`).
(def (%split-closed-lexeme-prefix (buf : :string))
  (let ((n (string-length buf)))
    (let lp ((i 0) (in-q? #f) (esc? #f) (cut 0))
      (if (fx>= i n)
        (if (and (not in-q?) (fx> n 0) (not (%word-char? (string-ref buf (fx- n 1)))))
          (values buf "")
          (values (substring buf 0 cut) (substring buf cut n)))
        (let ((c (string-ref buf i)))
          (cond
            (in-q?
             (cond
               (esc? (lp (fx+ i 1) #t #f cut))
               ((char=? c #\\) (lp (fx+ i 1) #t #t cut))
               ((char=? c #\") (lp (fx+ i 1) #f #f (fx+ i 1)))
               (else (lp (fx+ i 1) #t #f cut))))
            ((char=? c #\")
             (lp (fx+ i 1) #t #f cut))
            ((%word-char? c)
             (lp (fx+ i 1) #f #f cut))
            (else
             (lp (fx+ i 1) #f #f (fx+ i 1)))))))))

(def (%lso-advance-token! (self : lr-structural-oracle) (tok : :fixnum)) => :void
  (using (o self :- lr-structural-oracle)
    (when (lr-checkpoint? o.checkpoint)
      (let ((frag (with-catch %structural-grammar-engine-record-fault-empty-str!
                              (lambda () (BpeCodecIface-decode-tokens o.bpe-codec (list tok))))))
        (when (and (string? frag) (fx> (string-length frag) 0))
          (let ((buf (string-append o.pending-text frag)))
            (let-values (((closed rest) (%split-closed-lexeme-prefix buf)))
              (if (fx> (string-length closed) 0)
                (let ((toks (lex-source-with-grammar-entry (grammar-turn-snapshot-entry o.snapshot) closed)))
                  (set! o.pending-text rest)
                  (when (pair? toks)
                    (lr-structural-oracle-advance-lexeme! o closed)))
                (set! o.pending-text buf))))))))
  (void))

(def (%lso-reset! (self : lr-structural-oracle)) => :void
  (using (o self :- lr-structural-oracle)
    (let ((rt (compiled-grammar-entry-lr-runtime (grammar-turn-snapshot-entry o.snapshot))))
      (set! o.checkpoint (lr-initial-checkpoint rt '()))
      (set! o.pending-text "")))
  (void))

(implement StructuralGrammarOracleIface lr-structural-oracle
  (probe-forced-span! %lso-probe-forced!)
  (probe-closed-set!  %lso-probe-closed!)
  (advance-token!     %lso-advance-token!)
  (reset-oracle!      %lso-reset!))

(def (make-lr-structural-oracle-iface (snapshot : grammar-turn-snapshot)
                                      bpe-codec
                                      (asp-overlay-opt #f)
                                      (scope-key : :string := "default")
                                      (max-chain-steps : :fixnum := 16))
  (unless (BpeCodecIface? bpe-codec)
    (error "LrStructuralZeroDramEngine: bpe-codec must implement BpeCodecIface" bpe-codec))
  (let* ((rt   (compiled-grammar-entry-lr-runtime (grammar-turn-snapshot-entry snapshot)))
         (cp0  (lr-initial-checkpoint rt '()))
         (plat (active-execution-platform))
         (pcap (fxmax 64 (if (and plat (fixnum? (.@ plat max-batch))) (:- (.@ plat max-batch) :fixnum) 64)))
         (raw  (make-lr-structural-oracle
                 snapshot cp0 bpe-codec asp-overlay-opt scope-key
                 (make-hash-table-eqv) (make-hash-table-eqv)
                 (fxmax 1 (fxmin pcap max-chain-steps))
                 "" (make-atomic-fxbox 0))))
    (values (StructuralGrammarOracleIface raw) raw)))

(def (lr-structural-oracle-state (o : lr-structural-oracle)) => :fixnum
  (let ((cp (lr-structural-oracle-checkpoint o)))
    (if (lr-checkpoint? cp) (lr-checkpoint-state cp) -1)))

;; True once the persistent LR(1) parser reached EOF or a strictly `$EOF`-only accepting state.
(def (lr-structural-oracle-accepted? (o : lr-structural-oracle)) => :boolean
  (let ((cp (lr-structural-oracle-checkpoint o)))
    (or (not (lr-checkpoint? cp))
        (let ((exp (grammar-snapshot-state-expectation (lr-structural-oracle-snapshot o) (lr-checkpoint-state cp))))
          (and (lr-state-expectation? exp)
               (let ((e (:- exp lr-state-expectation)))
                 (and (lr-state-expectation-allows-eof? e)
                      (null? (lr-state-expectation-literals e))
                      (null? (lr-state-expectation-token-kinds e)))))))))

(def (lr-structural-oracle-digest (o : lr-structural-oracle)) => :string
  (grammar-turn-snapshot-grammar-digest (lr-structural-oracle-snapshot o)))
(def (lr-structural-oracle-stage (o : lr-structural-oracle)) => :symbol
  (grammar-turn-snapshot-promotion-stage (lr-structural-oracle-snapshot o)))
(def (lr-structural-oracle-last-step-us (o : lr-structural-oracle)) => :fixnum
  (atomic-fxbox-ref (lr-structural-oracle-last-step-us-af o) (memory-order acquire)))

(def (lr-structural-oracle-fork (o : lr-structural-oracle))
  (%lrs-rec! 9 1)
  (let ((child (make-lr-structural-oracle
                 (lr-structural-oracle-snapshot o) (lr-structural-oracle-checkpoint o)
                 (lr-structural-oracle-bpe-codec o) (lr-structural-oracle-asp-overlay-opt o)
                 (lr-structural-oracle-scope-key o) (lr-structural-oracle-forced-cache o)
                 (lr-structural-oracle-soft-cache o) (lr-structural-oracle-max-chain-steps o)
                 (lr-structural-oracle-pending-text o) (make-atomic-fxbox 0))))
    (values (StructuralGrammarOracleIface child) child)))

(def (lr-structural-oracle-pass0-seeds (o : lr-structural-oracle) (max-seeds : :fixnum := 16)) => :s32vector
  (let* ((plat (active-execution-platform))
         (pcap (fxmax 64 (if (and plat (fixnum? (.@ plat max-batch))) (:- (.@ plat max-batch) :fixnum) 64)))
         (cap  (fxmax 1 (fxmin pcap max-seeds)))
         (buf (make-s32vector cap 0))
         (n   (%lso-probe-closed! o -1 buf cap))
         (out (make-s32vector n 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (s32vector-set! out i (s32vector-ref buf i)))
    out))

;; ============================================================================
;; 5. Six-Guard Unified Incremental CST R0 Verifier (`ASP x Marlin` + CST)
;; ============================================================================

(defstruct cst-r0-reuse-receipt
  ((cone-id           : :string)
   (grammar-digest    : :string)
   (cst-subtree-hash  : :string)
   (spec-complete?    : :boolean)
   (clean-cst?        : :boolean)
   (from-0ulp?        : :boolean)
   (world-epoch       : :fixnum)
   (policy-epoch      : :fixnum)
   (asp-gen           : :fixnum)
   (sealed-vt         : :fixnum)
   (sealed-kt         : :fixnum)
   (cached-tokens     : :s32vector))
  final: #t)

(defstruct cst-r0-reuse-verdict
  ((admitted? : :boolean)
   (reason    : :symbol)
   (tokens    : :s32vector))
  final: #t)

;; Each invalidation event is `(cons ev-vt ev-kt)` (two fixnums). Any malformed
;; event entry fails closed (`#t`, invalidating R0 direct emit).
(def (%any-bitemporal-invalidation? (events : :list)
                                    (sealed-vt : :fixnum) (sealed-kt : :fixnum)
                                    (query-vt : :fixnum) (query-kt : :fixnum)) => :boolean
  (let lp ((xs events)) => :boolean
    (cond
      ((null? xs) #f)
      ((let ((ev (car xs)))
         (or (not (pair? ev))
             (not (fixnum? (car ev)))
             (not (fixnum? (cdr ev)))))
       #t)
      ((let ((ev (car xs)))
         (event-invalidates-since? sealed-vt sealed-kt query-vt query-kt
                                   (:- (car ev) :fixnum) (:- (cdr ev) :fixnum)))
       #t)
      (else (lp (cdr xs))))))

(def (verify-six-guard-cst-r0-reuse (receipt : cst-r0-reuse-receipt)
                                    (pinned-snapshot : grammar-turn-snapshot)
                                    asp-overlay) => cst-r0-reuse-verdict
  (let ((reject (lambda ((why : :symbol)) => cst-r0-reuse-verdict
                  (%lrs-rec! 5 1)
                  (make-cst-r0-reuse-verdict #f why '#s32()))))
    (cond
      ((not (AspMarlinSnapshotIface? asp-overlay))
       (reject 'missing-asp-marlin-overlay))
      ((not (and (cst-r0-reuse-receipt-spec-complete? receipt)
                 (eq? (grammar-turn-snapshot-promotion-stage pinned-snapshot) 'r1-hard-certified)))
       (reject 'guard-spec-incomplete))
      ((not (cst-r0-reuse-receipt-clean-cst? receipt))
       (reject 'guard-dirty-cst-subtree))
      ((not (cst-r0-reuse-receipt-from-0ulp? receipt))
       (reject 'guard-non-0ulp-provenance))
      ((not (AspMarlinSnapshotIface-cone-clean? asp-overlay (cst-r0-reuse-receipt-cone-id receipt)))
       (reject 'guard-cone-dirty))
      ((not (AspMarlinSnapshotIface-taint-clean? asp-overlay (cst-r0-reuse-receipt-cone-id receipt)))
       (reject 'guard-tainted-cone))
      ((not (fx= (cst-r0-reuse-receipt-world-epoch receipt)
                 (AspMarlinSnapshotIface-world-epoch asp-overlay)))
       (reject 'guard-world-epoch-mismatch))
      ((not (and (fx= (cst-r0-reuse-receipt-policy-epoch receipt)
                      (AspMarlinSnapshotIface-policy-epoch asp-overlay))
                 (fx= (cst-r0-reuse-receipt-policy-epoch receipt)
                      (grammar-turn-snapshot-policy-epoch pinned-snapshot))))
       (reject 'guard-policy-epoch-mismatch))
      ((not (string=? (cst-r0-reuse-receipt-grammar-digest receipt)
                      (grammar-turn-snapshot-grammar-digest pinned-snapshot)))
       (reject 'guard-grammar-digest-mismatch))
      ((not (fx= (cst-r0-reuse-receipt-asp-gen receipt)
                 (AspMarlinSnapshotIface-current-asp-generation asp-overlay)))
       (reject 'guard-asp-generation-stale))
      ((fx> (AspMarlinSnapshotIface-latest-knowledge-time asp-overlay)
            (cst-r0-reuse-receipt-sealed-kt receipt))
       (reject 'guard-late-knowledge-retraction))
      ((%any-bitemporal-invalidation?
         (AspMarlinSnapshotIface-invalidating-events asp-overlay (cst-r0-reuse-receipt-cone-id receipt))
         (cst-r0-reuse-receipt-sealed-vt receipt)
         (cst-r0-reuse-receipt-sealed-kt receipt)
         (fxmax (cst-r0-reuse-receipt-sealed-vt receipt)
                (AspMarlinSnapshotIface-latest-knowledge-time asp-overlay))
         (fxmax (cst-r0-reuse-receipt-sealed-kt receipt)
                (AspMarlinSnapshotIface-latest-knowledge-time asp-overlay)))
       (reject 'guard-bitemporal-invalidated))
      ((fx<= (s32vector-length (cst-r0-reuse-receipt-cached-tokens receipt)) 0)
       (reject 'guard-empty-cached-span))
      (else
       (%lrs-rec! 4 1)
       (make-cst-r0-reuse-verdict #t 'admitted (cst-r0-reuse-receipt-cached-tokens receipt))))))

;; ============================================================================
;; 6. Canonical Cross-Campaign Flush Ordering (`Tail -> R1-Lazy-Sync -> Wave`)
;; ============================================================================

(defstruct canonical-flush-stage
  ((kind  : :symbol)
   (pos0  : :fixnum)
   (count : :fixnum))
  final: #t)

(defstruct canonical-flush-plan
  ((valid?    : :boolean)
   (reason    : :symbol)
   (stages    : :list)
   (next-pos  : :fixnum))
  final: #t)

(def (compute-canonical-flush-plan (base-pos : :fixnum)
                                   (tail-count : :fixnum)
                                   (r1-sync-count : :fixnum)
                                   (wave-count : :fixnum)) => canonical-flush-plan
  (if (or (fx< base-pos 0) (fx< tail-count 0) (fx< r1-sync-count 0) (fx< wave-count 0))
    (make-canonical-flush-plan #f 'negative-position-or-count '() base-pos)
    (let* ((p0     base-pos)
           (stages '())
           (p1     (if (fx> tail-count 0)
                     (begin
                       (set! stages (cons (make-canonical-flush-stage 'early-exit-tail p0 tail-count) stages))
                       (fx+ p0 tail-count))
                     p0))
           (p2     (if (fx> r1-sync-count 0)
                     (begin
                       (set! stages (cons (make-canonical-flush-stage 'r1-lazy-sync p1 r1-sync-count) stages))
                       (fx+ p1 r1-sync-count))
                     p1))
           (p3     (if (fx> wave-count 0)
                     (begin
                       (set! stages (cons (make-canonical-flush-stage 'bifurcation-wave p2 wave-count) stages))
                       (fx+ p2 wave-count))
                     p2)))
      (make-canonical-flush-plan #t 'ok (reverse stages) p3))))

(def (%flush-stage-rank (kind : :symbol)) => :fixnum
  (cond
    ((eq? kind 'early-exit-tail)  0)
    ((eq? kind 'r1-lazy-sync)     1)
    ((eq? kind 'bifurcation-wave) 2)
    (else -1)))

(def (verify-canonical-flush-order (stages : :list) (expected-base-pos : :fixnum)) => :boolean
  (let lp ((xs stages) (prev-rank -1 :- :fixnum) (cur-pos expected-base-pos :- :fixnum)) => :boolean
    (if (null? xs)
      #t
      (let ((st (car xs)))
        (if (not (canonical-flush-stage? st))
          #f
          (let* ((s    (:- st canonical-flush-stage))
                 (rk   (%flush-stage-rank (canonical-flush-stage-kind s)))
                 (pos0 (canonical-flush-stage-pos0 s))
                 (cnt  (canonical-flush-stage-count s)))
            (if (and (fx>= rk 0)
                     (fx> rk prev-rank)
                     (fx> cnt 0)
                     (fx= pos0 cur-pos))
              (lp (cdr xs) rk (fx+ pos0 cnt))
              #f)))))))

;; ============================================================================
;; 7. POO Prototype Descriptor
;; ============================================================================

(.def LrStructuralZeroDramEngine.
  namespace:               'Runtime.Decode.Features.StructuralGrammar
  feature:                 'structural-grammar
  parser-library:          'gerbil-parser
  persistent-fork-o1?:     #t
  bpe-roundtrip-required?: #t
  six-guard-unified-r0?:   #t
  zero-hot-path-ipc?:      #t
  zero-vocab-scan?:        #t
  canonical-flush-order?:  #t
  telemetry-sink:          default-lr-structural-telemetry-sink)
