// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package RankedTokenizerRules {
    private import ScalarValues::*;
    private import TokenizerByteView::MergeRank;

    private calc def CheckPair {
        in rules : MergeRank[0..*] ordered nonunique; in i : Integer; in j : Integer;
        return : Boolean;
        attribute n : Integer = rules->SequenceFunctions::size();
        if i > n ? true else if j > n ? CheckPair(rules,i+1,i+1)
        else if i < j and rules#(i).priority >= rules#(j).priority ? false
        else if rules#(j).outputId == rules#(i).leftId or rules#(j).outputId == rules#(i).rightId ? false
        else CheckPair(rules,i,j+1)
    }
    calc def AdmitRankPipeline {
        doc /* The loader supplies the effective dictionary after resolving pair lookup. A current or later output feeding an earlier operand disqualifies this specialization. These facts depend on the image, so the compiler can qualify it once per load. */
        in rules : MergeRank[0..*] ordered nonunique;
        return : Boolean;
        CheckPair(rules,1,1)
    }
}
