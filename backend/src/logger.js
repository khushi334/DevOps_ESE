// Minimal structured (JSON) logger. One JSON object per line is easy to search in CloudWatch Logs.
// Never pass secrets, tokens, or full request bodies to this logger.

function write(level, message, fields = {}) {
  if (process.env.LOG_LEVEL === 'silent') return
  const entry = { time: new Date().toISOString(), level, message, ...fields }
  const line = JSON.stringify(entry)
  if (level === 'error') console.error(line)
  else console.log(line)
}

export const logger = {
  info: (message, fields) => write('info', message, fields),
  warn: (message, fields) => write('warn', message, fields),
  error: (message, fields) => write('error', message, fields),
}
