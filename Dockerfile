FROM node:24-alpine
WORKDIR /app
COPY demo/package*.json demo/
RUN npm ci --prefix demo --omit=dev --ignore-scripts --no-audit --no-fund
COPY coach/deepseek.mjs coach/
COPY demo/cache.mjs demo/probe-redis.mjs demo/check.mjs demo/
COPY demo/live.js demo/detector.js demo/
COPY demo/index.html demo/app.js demo/style.css demo/server.mjs demo/normal.json demo/pitch.json demo/rhythm.json demo/silent.json demo/
ENV NODE_ENV=production DEMO_HOST=0.0.0.0 PORT=8790
USER node
EXPOSE 8790
HEALTHCHECK --interval=30s --timeout=5s CMD node -e "fetch('http://127.0.0.1:'+process.env.PORT+'/healthz').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
CMD ["node", "demo/server.mjs"]
