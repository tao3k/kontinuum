;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/chat-templates
;;; Feature:   Declarative POO-driven Chat Template Encoders (`gemma4-turn`,
;;;            `qwen4-chatml`, standard ChatML) and Lock-Free COW Monoidal
;;;            Per-Turn Token Cache (`0` mutexes, `O(1)` amortized turn encode).

(import :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/models/mtl-graph/dsl)

(export
  mtl-graph-make-turn-encoder)

(def (gemma4-template-opens-thinking? (enable-thinking? : :boolean)) => :boolean enable-thinking?)
(def (qwen4-template-opens-thinking? (enable-thinking? : :boolean)) => :boolean enable-thinking?)

(def (%replace-space-spm s)
  (let* ((u (string->utf8 s))
         (n (u8vector-length u)))
    (let lp ((i 0) (acc '()))
      (if (>= i n)
        (utf8->string (list->u8vector (reverse acc)))
        (let ((b (u8vector-ref u i)))
          (if (= b 32)
            (lp (+ i 1) (cons #x81 (cons #x96 (cons #xE2 acc))))
            (lp (+ i 1) (cons b acc))))))))

(def (%spm-encode-text tok text nl-tok)
  (let ((n (string-length text)))
    (let lp ((pos 0) (acc '()))
      (if (>= pos n)
        (reverse acc)
        (if (char=? (string-ref text pos) #\newline)
          (lp (+ pos 1) (cons nl-tok acc))
          (let ((end (let f ((j pos))
                       (if (or (>= j n) (char=? (string-ref text j) #\newline)) j (f (+ j 1))))))
            (let* ((seg (substring text pos end))
                   (ids (mg-tok-encode-list tok (%replace-space-spm seg))))
              (lp end (append (reverse ids) acc)))))))))

;; Lock-free COW bounded monoidal per-turn token cache (ZERO mutexes, O(1) read,
;; eliminates O(T^2) BPE re-encoding across long conversations while preserving
;; 100% bit-identical token sequences).
(def (%make-turn-token-cache (cap : :fixnum := 256))
  (let ((ht-ab (make-atomic-box (make-hash-table))))
    (lambda (key thunk)
      (let* ((cur (atomic-box-ref ht-ab (memory-order acquire)))
             (hit (hash-get cur key)))
        (or hit
            (let ((val (thunk)))
              (atomic-box-update! ht-ab
                (lambda (snap)
                  (let ((nxt (if (fx>= (hash-length snap) cap)
                               (make-hash-table)
                               (let ((c (make-hash-table)))
                                 (hash-for-each (lambda (k v) (hash-put! c k v)) snap)
                                 c))))
                    (hash-put! nxt key val)
                    nxt)))
              val))))))

(def (%trim-ascii-ws (s : :string)) => :string
  (let ((n (string-length s)))
    (let l0 ((i 0))
      (if (and (fx< i n)
               (let ((c (string-ref s i)))
                 (or (char=? c #\space) (char=? c #\newline)
                     (char=? c #\return) (char=? c #\tab))))
        (l0 (fx+ i 1))
        (let l1 ((j n))
          (if (and (fx> j i)
                   (let ((c (string-ref s (fx- j 1))))
                     (or (char=? c #\space) (char=? c #\newline)
                         (char=? c #\return) (char=? c #\tab))))
            (l1 (fx- j 1))
            (if (and (fx= i 0) (fx= j n)) s (substring s i j))))))))

(def (mtl-graph-make-turn-encoder tmpl-kind t-toks bos-id)
  (let ((tcache (%make-turn-token-cache 256)))
    (cond
     ((string=? tmpl-kind "gemma4-turn")
      ;; Canonical Gemma-4 GGUF Jinja template tokens:
      ;; [turn_start=105, turn_end=106, chan_start=100, chan_end=101, nl=107, think=98]
      ;; Official structure:
      ;;   <bos>
      ;;   (if (or thinking? first-is-system-or-dev)
      ;;       <|turn>system\n [when thinking?: <|think|>\n] [trimmed system] <turn|>\n)
      ;;   for each remaining turn: <|turn>{user|model}\n{content}<turn|>\n
      ;;   generation prompt: <|turn>model\n [when not thinking?: <|channel>thought\n<channel|>]
      (let ((t-st (if (>= (length t-toks) 1) (list-ref t-toks 0) 105))
            (t-en (if (>= (length t-toks) 2) (list-ref t-toks 1) 106))
            (c-st (if (>= (length t-toks) 3) (list-ref t-toks 2) 100))
            (c-en (if (>= (length t-toks) 4) (list-ref t-toks 3) 101))
            (nl   (if (>= (length t-toks) 5) (list-ref t-toks 4) 107))
            (th-t (if (>= (length t-toks) 6) (list-ref t-toks 5) 98)))
        (lambda (tok turns)
          (let* ((thinking?  (gemma4-template-opens-thinking? (and (current-enable-thinking?) #t)))
                 (first-sys? (and (pair? turns)
                                  (let ((r0 (caar turns)))
                                    (or (string=? r0 "system") (string=? r0 "developer")))))
                 (sys-body   (if first-sys? (%trim-ascii-ws (cdar turns)) ""))
                 (loop-turns (if first-sys? (cdr turns) turns))
                 (acc        (list bos-id)))
            (when (or thinking? first-sys?)
              (let ((hdr-rev
                     (tcache (string-append "g4sys:" (if thinking? "1:" "0:") sys-body)
                       (lambda ()
                         (let ((s (list t-st)))
                           (set! s (append (reverse (%spm-encode-text tok "system\n" nl)) s))
                           (when thinking?
                             (set! s (cons th-t s))
                             (set! s (cons nl s)))
                           (when (fx> (string-length sys-body) 0)
                             (set! s (append (reverse (%spm-encode-text tok sys-body nl)) s)))
                           (set! s (cons t-en s))
                           (cons nl s))))))
                (set! acc (append hdr-rev acc))))
            (for-each
              (lambda (rc)
                (let* ((role     (car rc))
                       (eff-role (if (string=? role "assistant") "model" role))
                       (content  (if (string=? eff-role "model") (cdr rc) (%trim-ascii-ws (cdr rc))))
                       (seg-rev
                        (tcache (string-append "g4t:" eff-role "\x00;" content)
                          (lambda ()
                            (let ((s (list t-st)))
                              (set! s (append (reverse (%spm-encode-text tok eff-role nl)) s))
                              (set! s (cons nl s))
                              (when (fx> (string-length content) 0)
                                (set! s (append (reverse (%spm-encode-text tok content nl)) s)))
                              (set! s (cons t-en s))
                              (cons nl s))))))
                  (set! acc (append seg-rev acc))))
              loop-turns)
            (set! acc (cons t-st acc))
            (set! acc (append (reverse (%spm-encode-text tok "model\n" nl)) acc))
            (unless thinking?
              (set! acc (cons c-st acc))
              (set! acc (append (reverse (%spm-encode-text tok "thought\n" nl)) acc))
              (set! acc (cons c-en acc)))
            (reverse acc)))))
     ((string=? tmpl-kind "qwen4-chatml")
      ;; Canonical Qwen4 GGUF Jinja template tokens:
      ;; [im_start=248045, im_end=248046, think_start=248068, think_end=248069]
      ;; Official structure:
      ;;   user/system: <|im_start|>{role}\n{content}<|im_end|>\n
      ;;   assistant:   <|im_start|>assistant\n<think></think>{trimmed_content}<|im_end|>\n
      ;;   gen prompt:  <|im_start|>assistant\n<think> (thinking=on)
      ;;                <|im_start|>assistant\n<think></think> (thinking=off)
      (let ((im-s (if (>= (length t-toks) 1) (list-ref t-toks 0) 248045))
            (im-e (if (>= (length t-toks) 2) (list-ref t-toks 1) 248046))
            (th-s (if (>= (length t-toks) 3) (list-ref t-toks 2) 248068))
            (th-e (if (>= (length t-toks) 4) (list-ref t-toks 3) 248069)))
        (lambda (tok turns)
          (let ((acc '()))
            (for-each
              (lambda (rc)
                (let* ((raw-role (car rc))
                       (eff-role (if (string=? raw-role "developer") "system" raw-role))
                       (content  (if (string=? eff-role "assistant") (%trim-ascii-ws (cdr rc)) (cdr rc)))
                       (seg-rev
                        (tcache (string-append "q4t:" eff-role "\x00;" content)
                          (lambda ()
                            (let ((s (list im-s)))
                              (set! s (append (reverse (mg-tok-encode-list tok eff-role)) s))
                              (set! s (append (reverse (mg-tok-encode-list tok "\n")) s))
                              (when (string=? eff-role "assistant")
                                (set! s (cons th-s s))
                                (set! s (cons th-e s)))
                              (when (fx> (string-length content) 0)
                                (set! s (append (reverse (mg-tok-encode-list tok content)) s)))
                              (set! s (cons im-e s))
                              (append (reverse (mg-tok-encode-list tok "\n")) s))))))
                  (set! acc (append seg-rev acc))))
              turns)
            (set! acc (cons im-s acc))
            (set! acc (append (reverse (mg-tok-encode-list tok "assistant\n")) acc))
            (set! acc (cons th-s acc))
            (unless (qwen4-template-opens-thinking? (and (current-enable-thinking?) #t))
              (set! acc (cons th-e acc)))
            (reverse acc)))))
     (else
      ;; Standard ChatML (`qwen2`, `qwen3`, `llama` instruct)
      (lambda (tok turns)
        (let ((acc '()))
          (for-each
            (lambda (rc)
              (let ((seg-rev
                     (tcache (string-append "cm:" (car rc) "\x00;" (cdr rc))
                       (lambda ()
                         (reverse (mg-tok-encode-list tok
                                    (string-append "<|im_start|>" (car rc) "\n" (cdr rc) "<|im_end|>\n")))))))
                (set! acc (append seg-rev acc))))
            turns)
          (let ((sfx-rev (tcache "cm:__assistant_sfx__"
                           (lambda () (reverse (mg-tok-encode-list tok "<|im_start|>assistant\n"))))))
            (set! acc (append sfx-rev acc)))
          (reverse acc)))))))
