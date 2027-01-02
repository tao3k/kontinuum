;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 OOPP Graph Layer Boundary Scanner & Protected Spine Mask Synthesizer
;;; (`runtime/wavefront/oopp-graph-scanner.ss`, REQ-EMMU-76/82/83).
;;;
;;; Pure structural analysis over `gpu-program` op descriptors (`scan-gpu-prog-oopp-meta`)
;;; and token-level sink/tail/OrgContext/AST protected-spine mask synthesis
;;; (`build-wave-protected-spine-mask!`), re-exported by `oopp-wave-planner.ss`.

(import (only-in :tao3k/kontinuum/runtime/oopp-prefill/six-law-prefill
                 six-law-project-org-spine-spans!)
        "device-program.ss")

(export
  current-oopp-org-spine-spans
  (struct-out oopp-layer-desc)
  (struct-out oopp-graph-meta)
  scan-gpu-prog-oopp-meta
  build-wave-protected-spine-mask!)

;; Thread/actor-local `OrgContext` Stratum-0 Anchor & ISO GQL awakened Stratum-1 spans
;; (`(lo . hi)` pairs, Theorem SL-4 / `[RED-NEG-SL-3]`: 100% immune to OOPP compaction).
(def current-oopp-org-spine-spans (make-parameter '()))

(def (%clamp-int val lo hi)
  (max lo (min hi val)))

(defstruct oopp-layer-desc
  ((layer-idx   : :fixnum)
   (start-op    : :fixnum)
   (end-op      : :fixnum)
   (attn-res-op : :fixnum)
   (is-rec?     : :boolean)
   (is-par-moe? : :boolean)
   (b-x         : :fixnum)
   (b-h         : :fixnum)
   (b-o         : :fixnum)
   (H           : :fixnum)
   (eps-bits    : :fixnum)
   (ffn-norm-op : :fixnum)
   (ffn-glu-op  : :fixnum)
   (ffn-down-op : :fixnum)
   (ffn-res-op  : :fixnum)
   (router-op   : :fixnum))
  transparent: #t
  final: #t)

(defstruct oopp-graph-meta
  ((eligible?          : :boolean)
   (mode               : :symbol)      ;; 'pyramid-moe | 'pyramid-gdn-attn | 'pyramid-hc-gdn-moe | 'none
   (n-layers           : :fixnum)
   (H                  : :fixnum)
   (b-x                : :fixnum)
   (layers             : :vector)      ;; vector of oopp-layer-desc
   (attn-layer-indices : :vector)      ;; vector: attn-op-ordinal -> layer-idx
   (n-streams          : :fixnum)      ;; 1 for standard residual, 4 for HC residual stream
   (b-hc-tmp           : :fixnum)      ;; scratch buf of width `n-streams * H` (`b1` of hc-group-rmsnorm)
   (layer-swa-wins     : :u32vector))  ;; per-layer sliding window (`0` for global/GDN, `> 0` for SWA)
  constructor: :init!
  transparent: #t
  final: #t)

(defmethod {:init! oopp-graph-meta}
  (lambda (self eligible? mode n-layers H b-x layers attn-layer-indices
           (n-streams 1) (b-hc-tmp -1) (layer-swa-wins #f))
    (struct-instance-init!
      self eligible? mode n-layers H b-x layers attn-layer-indices n-streams b-hc-tmp
      (if (u32vector? layer-swa-wins) layer-swa-wins (make-u32vector (fxmax 0 n-layers) 0)))))

;; ---------------------------------------------------------------------------
;; 1. Single-Pass Graph Layer Boundary Scanner (Cached on `gpu-program`)
;; ---------------------------------------------------------------------------
(def (%scan-layer-ffn prog nops op b-x start-op attn-res-op rec? saw-qkv? b-h b-o H eps-bits lidx)
  (let scan-f ((j (+ attn-res-op 1))
               (fnorm -1) (fglu -1) (fdown -1) (frouter -1))
    (if (>= j nops)
      (values #f nops)
      (begin
        (gpu-prog-read-op prog j op)
        (let ((kj (u32vector-ref op 0)))
          (cond
            ((and (= kj +mg-op-merge-norm-scale+) (= (u32vector-ref op 3) b-x))
             (values (make-oopp-layer-desc
                       lidx start-op (+ j 1) attn-res-op rec? #t
                       b-x b-h b-o H eps-bits fnorm fglu fdown -1 frouter)
                     (+ j 1)))
            ((and (= kj +mg-op-residual-add+) (= (u32vector-ref op 1) b-x))
             (values (make-oopp-layer-desc
                       lidx start-op (+ j 1) attn-res-op rec? #f
                       b-x b-h b-o H eps-bits fnorm fglu fdown j frouter)
                     (+ j 1)))
            (else
             (scan-f (+ j 1)
                     (if (and (< fnorm 0) (= kj +mg-op-rmsnorm+) (= (u32vector-ref op 1) b-x)) j fnorm)
                     (if (and (< fglu 0) (= kj +mg-op-glu-linear+)) j fglu)
                     (if (and (< fdown 0) (>= fglu 0) (= kj +mg-op-linear+)) j fdown)
                     (if (and (< frouter 0) (= kj +mg-op-router-topk+)) j frouter)))))))))

(def (%scan-hc-graph-layers prog nops op read-k b-x H ns)
  (let ((b-hc-tmp -1))
    (let lp ((i 1) (lidx 0) (layers-rev '()) (attn-rev '()))
      (if (>= (+ i 4) nops)
        (let* ((layers (list->vector (reverse layers-rev)))
               (nl     (vector-length layers))
               (alidx  (list->vector (reverse attn-rev)))
               (ok?    (and (>= nl 4) (>= b-hc-tmp 0))))
          (make-oopp-graph-meta
            ok? (if ok? 'pyramid-hc-gdn-moe 'none) nl H b-x layers alidx ns b-hc-tmp))
        (let ((ki (read-k i)))
          (cond
            ;; Final LM-head epilogue: `hc-group-rmsnorm`, `hc-coeffs`, `hc-pre-mix`, `lm-head-argmax`
            ((and (= ki +mg-op-hc-group-rmsnorm+)
                  (= (+ i 4) nops)
                  (= (read-k (+ i 3)) +mg-op-lm-head-argmax+))
             (lp nops lidx layers-rev attn-rev))
            ((and (= ki +mg-op-hc-group-rmsnorm+) (= (u32vector-ref op 1) b-x))
             (when (< b-hc-tmp 0) (set! b-hc-tmp (u32vector-ref op 2)))
             (let scan-sub1 ((j (+ i 1)) (b-h -1) (rec? #f) (saw-qkv? #f))
               (if (>= j nops)
                 (lp nops lidx layers-rev attn-rev)
                 (let ((kj (read-k j)))
                   (cond
                     ((and (= kj +mg-op-hc-post-inject+) (= (u32vector-ref op 1) b-x))
                      (let ((b-o (u32vector-ref op 2))
                            (ares j))
                        (let scan-sub2 ((m (+ j 1)) (frouter -1))
                          (if (>= m nops)
                            (lp nops lidx layers-rev attn-rev)
                            (let ((km (read-k m)))
                              (cond
                                ((and (= km +mg-op-hc-post-inject+) (= (u32vector-ref op 1) b-x))
                                 ;; Include optional Layer-0 trailing PLE ops (`linear* -> ple-gate-conv`)
                                 (let* ((after (+ m 1))
                                        (end-op
                                          (let scan-ple ((p after))
                                            (cond
                                              ((>= p nops) after)
                                              ((= (read-k p) +mg-op-hc-group-rmsnorm+) after)
                                              ((= (read-k p) +mg-op-ple-gate-conv+) (+ p 1))
                                              ((< (- p after) 4) (scan-ple (+ p 1)))
                                              (else after)))))
                                   (lp end-op
                                       (+ lidx 1)
                                       (cons (make-oopp-layer-desc
                                               lidx i end-op ares rec? #t
                                               b-x (if (>= b-h 0) b-h b-o) b-o H 0 -1 -1 -1 -1 frouter)
                                             layers-rev)
                                       (if saw-qkv? (cons lidx attn-rev) attn-rev))))
                                (else
                                 (scan-sub2 (+ m 1)
                                            (if (and (< frouter 0) (= km +mg-op-router-topk+)) m frouter)))))))))
                     (else
                      (scan-sub1 (+ j 1)
                                 (if (and (< b-h 0) (= kj +mg-op-hc-up-mix+)) (u32vector-ref op 3) b-h)
                                 (or rec? (= kj +mg-op-gdn-recurrence+))
                                 (or saw-qkv? (= kj +mg-op-qkv-prep+)))))))))
            (else
             (lp (+ i 1) lidx layers-rev attn-rev))))))))

(def (scan-gpu-prog-oopp-meta prog)
  (or (gpu-prog-oopp-layer-meta prog)
      (let* ((nops (gpu-prog-op-count prog))
             (op   (make-u32vector 40 0))
             (read-k (lambda (i) (gpu-prog-read-op prog i op) (u32vector-ref op 0)))
             (none-meta (make-oopp-graph-meta #f 'none 0 0 -1 '#() '#() 1 -1)))
        (if (< nops 8)
          (begin (gpu-prog-set-oopp-layer-meta! prog none-meta '#()) none-meta)
          (let* ((k0  (read-k 0))
                 (b-x (u32vector-ref op 1))
                 (H   (u32vector-ref op 25))
                 (ns  (let ((v (u32vector-ref op 26))) (if (> v 0) v 1))))
            (cond
              ((or (not (= k0 +mg-op-embed+)) (< H 64) (not (= (modulo (* ns H) 64) 0)) (> ns 8))
               (gpu-prog-set-oopp-layer-meta! prog none-meta '#()) none-meta)
              ((> ns 1)
               (let ((meta (%scan-hc-graph-layers prog nops op read-k b-x H ns)))
                 (gpu-prog-set-oopp-layer-meta! prog meta (oopp-graph-meta-attn-layer-indices meta))
                 meta))
              (else
               (let lp ((i 1) (lidx 0) (layers-rev '()) (attn-rev '()) (swa-rev '())
                        (has-rec? #f) (has-hc? #f) (has-par-moe? #f))
                 (if (or has-hc? (>= (+ i 1) nops))
                   (let* ((layers (list->vector (reverse layers-rev)))
                          (nl     (vector-length layers))
                          (alidx  (list->vector (reverse attn-rev)))
                          (swav   (list->u32vector (reverse swa-rev)))
                          (mode   (cond
                                    ((or has-hc? (< nl 4)) 'none)
                                    ((not has-rec?)        'pyramid-moe)
                                    ((not has-par-moe?)    'pyramid-gdn-attn)
                                    (else                  'none)))
                          (meta   (make-oopp-graph-meta
                                    (not (eq? mode 'none)) mode nl H b-x layers alidx 1 -1 swav)))
                     (gpu-prog-set-oopp-layer-meta! prog meta alidx)
                     meta)
                   (let ((ki (read-k i)))
                     (cond
                       ((= ki +mg-op-hc-group-rmsnorm+)
                        (lp nops lidx layers-rev attn-rev swa-rev has-rec? #t has-par-moe?))
                       ((and (= ki +mg-op-rmsnorm+)
                             (= (+ i 2) nops)
                             (= (read-k (+ i 1)) +mg-op-lm-head-argmax+))
                        (lp nops lidx layers-rev attn-rev swa-rev has-rec? has-hc? has-par-moe?))
                       ((and (= ki +mg-op-rmsnorm+) (= (u32vector-ref op 1) b-x))
                        (let ((b-h (u32vector-ref op 2))
                              (eps-bits (u32vector-ref op 33)))
                          (let scan-a ((j (+ i 1)) (rec? #f) (saw-qkv? #f) (swa-w 0))
                            (if (>= j nops)
                              (lp nops lidx layers-rev attn-rev swa-rev has-rec? #t has-par-moe?)
                              (let ((kj (read-k j)))
                                (cond
                                  ((or (and (= kj +mg-op-rmsnorm-add+) (= (u32vector-ref op 2) b-x))
                                       (and (= kj +mg-op-residual-add+) (= (u32vector-ref op 1) b-x)))
                                   (let ((b-o (if (= kj +mg-op-rmsnorm-add+)
                                                (u32vector-ref op 1)
                                                (u32vector-ref op 2))))
                                     (let-values (((ld next-i)
                                                   (%scan-layer-ffn prog nops op b-x i j rec? saw-qkv? b-h b-o H eps-bits lidx)))
                                       (if (not ld)
                                         (lp nops lidx layers-rev attn-rev swa-rev has-rec? #t has-par-moe?)
                                         (lp next-i
                                             (+ lidx 1)
                                             (cons ld layers-rev)
                                             (if saw-qkv? (cons lidx attn-rev) attn-rev)
                                             (cons swa-w swa-rev)
                                             (or has-rec? rec?)
                                             has-hc?
                                             (or has-par-moe? (oopp-layer-desc-is-par-moe? ld)))))))
                                  (else
                                   (scan-a (+ j 1)
                                           (or rec? (= kj +mg-op-gdn-recurrence+))
                                           (or saw-qkv? (= kj +mg-op-qkv-prep+))
                                           (if (= kj +mg-op-gqa-attn+) (u32vector-ref op 30) swa-w)))))))))
                       (else
                        (lp (+ i 1) lidx layers-rev attn-rev swa-rev has-rec? has-hc? has-par-moe?)))))))))))))

;; ---------------------------------------------------------------------------
;; 2. AST / Sink / Local-Tail Protected Spine Mask Synthesis
;; ---------------------------------------------------------------------------
(def (%structural-piece-bytes? u8 len)
  (let lp ((i 0))
    (if (>= i len)
      #f
      (let ((c (u8vector-ref u8 i)))
        (if (or (= c 10) (= c 13)            ;; newline / CR
                (= c 123) (= c 125)          ;; { }
                (= c 40) (= c 41)            ;; ( )
                (= c 91) (= c 93)            ;; [ ]
                (= c 60) (= c 62)            ;; < >
                (= c 58) (= c 59) (= c 61)   ;; : ; =
                (= c 35) (= c 96))           ;; # `
          #t
          (lp (+ i 1)))))))

;; Builds `spine-u32[0..cb-1]` (`1` = 100% pinned in sentinel bin 255).
;; Always pins Attention Sinks (`pos < 64`), Local Tail (`pos >= total-pf - 128`),
;; plus structural AST/delimiter tokens capped cleanly within the wave budget.
(def (build-wave-protected-spine-mask! (toks-s32 : :s32vector)
                                       (c0 : :fixnum)
                                       (cb : :fixnum)
                                       (total-pf : :fixnum)
                                       (decode-piece-fn #f))
  (let* ((spine    (make-u32vector cb 0))
         (tail-len (%clamp-int 256 64 1024))
         (tail-lo  (max 0 (- total-pf tail-len)))
         (n-sink   0)
         (n-tail   0)
         (n-spine  0)
         (tmp-u8   (and decode-piece-fn (make-u8vector 64 0))))
    ;; Pass 1: Attention Sinks (`pos < 64`), Local Tail (`pos >= total_pf - tail_len`),
    ;; & Wave-End Boundary (`last 32` tokens on bulk waves keep Super32 block + GDN conv1d exact!).
    (let ((wend-lo (max 0 (- cb (if (<= (+ c0 cb) tail-lo) 32 4)))))
      (do ((b 0 (+ b 1))) ((= b cb))
        (let ((pos (+ c0 b)))
          (cond
            ((< pos 64)
             (u32vector-set! spine b 1)
             (set! n-sink (+ n-sink 1)))
            ((or (>= pos tail-lo) (>= b wend-lo))
             (u32vector-set! spine b 1)
             (set! n-tail (+ n-tail 1)))))))
    ;; Pass 1b (Theorem SL-4 & `[RED-NEG-SL-3]`): Unconditionally pin ALL tokens
    ;; belonging to `OrgContext` Stratum-0 Anchor & ISO GQL awakened Stratum-1 spans
    ;; BEFORE any fallback ASCII punctuation scoring!
    (let ((org-spans (current-oopp-org-spine-spans)))
      (when (pair? org-spans)
        (set! n-spine (+ n-spine (six-law-project-org-spine-spans! spine c0 cb org-spans)))))
    ;; Pass 2: Contiguous 32-Token AST-Span Spine (selects whole highest-AST-density blocks,
    ;; ZERO scattered punctuation tearing! On tail waves where 256 tail tokens are already pinned,
    ;; keep pin-cap tight at `max(base-pinned, cb/4)` so the 256-tok active tail stays 100% lossless
    ;; without inflating deep plateau width to 384!)
    (let* ((base-pinned (+ n-sink n-tail))
           (bulk?       (<= (+ c0 cb) tail-lo))
           (pin-cap     (if bulk?
                          (if (> n-sink 0) (max 128 (quotient cb 16)) (max 96 (quotient cb 16)))
                          (max base-pinned (quotient cb 4))))
           (extra-blks  (quotient (max 0 (- pin-cap base-pinned)) 32))
           (n-blks      (quotient cb 32)))
      (when (and (> extra-blks 0) (> n-blks 0))
        (let ((scores (make-vector n-blks -1)))
          (do ((bk 0 (+ bk 1))) ((= bk n-blks))
            (let* ((lo (* bk 32)) (hi (+ lo 32)) (pinned? #f) (sc 0))
              (do ((b lo (+ b 1))) ((= b hi))
                (if (= (u32vector-ref spine b) 1)
                  (set! pinned? #t)
                  (when (if decode-piece-fn
                          (let ((len (decode-piece-fn (s32vector-ref toks-s32 b) tmp-u8)))
                            (and (> len 0) (%structural-piece-bytes? tmp-u8 len)))
                          (= (modulo b 8) 0))
                    (set! sc (+ sc 1)))))
              (unless pinned? (vector-set! scores bk sc))))
          (do ((p 0 (+ p 1))) ((= p extra-blks))
            (let ((best-bk -1) (best-sc -1))
              (do ((bk 0 (+ bk 1))) ((= bk n-blks))
                (let ((sc (vector-ref scores bk)))
                  (when (> sc best-sc) (set! best-sc sc) (set! best-bk bk))))
              (when (>= best-bk 0)
                (vector-set! scores best-bk -1)
                (let ((lo (* best-bk 32)))
                  (do ((b lo (+ b 1))) ((= b (+ lo 32)))
                    (u32vector-set! spine b 1)
                    (set! n-spine (+ n-spine 1))))))))))
    (values spine n-sink n-tail n-spine)))
