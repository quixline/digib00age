/** An error from the main process as the person should read it: Electron wraps it in "Error invoking remote method 'x': Error: …". */
export function plainProblem(error: unknown): string {
  const message = error instanceof Error ? error.message : String(error);
  return message.replace(/^Error invoking remote method '[^']*':\s*/, '').replace(/^Error:\s*/, '');
}
