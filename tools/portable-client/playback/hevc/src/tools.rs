macro_rules! tools {
    ($($name:ident)*) => {
        #[derive(Clone, Copy)]
        pub enum Tool { $($name),* }

        #[cfg(debug_assertions)]
        const NAMES: &[&str] = &[$(stringify!($name)),*];
    };
}

tools! {
    ScalingListDefault ScalingListInSps ScalingListInPps ScalingListCopied LongTermPictures ReferenceSetPredicted
    SliceIdr SliceCra SliceBla SliceTrailing SliceLeadingDropped SliceFurther SliceDependent SliceQpDelta SliceChromaQpOffset
    DeblockingOverride DeblockingOff DeblockingAcrossSlicesOff FilterAcrossTilesOff Tiles Wavefront WavefrontInherited
    SplitFlag SplitForced TransquantBypass PartNxN Pcm IntraPlanar IntraDc IntraVertical IntraHorizontal IntraAngular IntraAngularNegative
    IntraMostProbable IntraRemaining IntraChromaDerived IntraChromaExplicit IntraChromaMode34 IntraSmoothing IntraStrongSmoothing
    IntraConstrained IntraNoNeighbours TransformSplit QpDelta ChromaQpOffset TransformSkip SignHiding ScanDiagonal ScanHorizontal ScanVertical
    LastPositionSuffix LevelRemaining LevelEscape Dst4 Dct4 Dct8 Dct16 Dct32 DcOnly ScaledTransform
    SaoMergeLeft SaoMergeUp SaoBand SaoEdge0 SaoEdge90 SaoEdge135 SaoEdge45 SaoTenBit SaoKeepsLossless
    DeblockLumaStrong DeblockLumaNormal DeblockLumaNormalSide DeblockChroma DeblockKeepsLossless
    CroppedPicture HashChecked
}

#[cfg(debug_assertions)]
static COUNTS: [std::sync::atomic::AtomicU64; NAMES.len()] = [const { std::sync::atomic::AtomicU64::new(0) }; NAMES.len()];

#[inline(always)]
pub fn used(tool: Tool) {
    #[cfg(debug_assertions)]
    COUNTS[tool as usize].fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    #[cfg(not(debug_assertions))]
    let _ = tool;
}

#[inline(always)]
pub fn used_if(condition: bool, tool: Tool) {
    if cfg!(debug_assertions) && condition {
        used(tool);
    }
}

#[cfg(debug_assertions)]
pub fn coverage() -> Vec<(&'static str, u64)> {
    NAMES.iter().zip(&COUNTS).map(|(name, count)| (*name, count.load(std::sync::atomic::Ordering::Relaxed))).collect()
}
