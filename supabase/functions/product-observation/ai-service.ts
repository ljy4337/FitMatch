import { analyze, AnalysisError } from './ai-core.mjs';

// Caller is authenticated by product-observation before entering this server-only service.
export async function ensureRawAnalysis(admin: any, userID: string, observationID: string) {
  const key = Deno.env.get('OPENAI_API_KEY') ?? Deno.env.get('fitmatch test key');
  if (!key) throw new AnalysisError('ai_not_configured', 503);
  const model = Deno.env.get('FITMATCH_AI_RAW_MODEL') ?? Deno.env.get('FITMATCH_AI_MODEL') ?? 'gpt-5.4-mini';
  const { data: reservation, error } = await admin.rpc('fitmatch_ai_raw_reserve', {
    p_user_id: userID, p_observation_id: observationID, p_model: model,
  });
  if (error || !reservation) throw new AnalysisError('ai_reservation_failed', 503);
  if (reservation.status === 'completed') return reservation.result;
  if (reservation.status !== 'reserved') throw new AnalysisError(`ai_${reservation.status}`, reservation.status === 'rate_limited' ? 429 : 409);
  try {
    const result = await analyze(reservation.input, model, key);
    const { data: saved, error: saveError } = await admin.rpc('fitmatch_ai_raw_finish', {p_analysis_id:reservation.analysis_id,p_result:result});
    if (saveError || !saved) throw new AnalysisError('ai_save_failed',503);
    return saved;
  } catch (error) {
    await admin.from('fitmatch_ai_product_analyses').update({status:'failed',result:{
        error:error instanceof AnalysisError ? error.code : 'ai_analysis_failed',
        rejected_output:error instanceof AnalysisError ? error.rejectedOutput ?? null : null,
      }})
      .eq('id',reservation.analysis_id).eq('status','pending');
    throw error;
  }
}
export { AnalysisError, isDefinitiveAnalysisRejection } from './ai-core.mjs';
