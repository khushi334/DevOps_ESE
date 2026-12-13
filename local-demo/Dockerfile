# Container image for the LOCAL blue-green demo.
# Built from artifact/app: the exact package `node scripts/package.mjs --strict` produces for
# CodeDeploy (backend code, built storefront, production node_modules, version.json).
#
#   docker build -f local-demo/Dockerfile -t bf-app:<version> artifact/app
FROM node:22-alpine

ENV NODE_ENV=production \
    PORT=3001

WORKDIR /app
COPY --chown=node:node . .

# Never run as root (same idea as the bfapp user on EC2).
USER node
EXPOSE 3001
CMD ["node", "src/server.js"]
