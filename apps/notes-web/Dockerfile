FROM node:26-alpine
WORKDIR /usr/src/app
COPY package.json server.js index.html ./
USER node
EXPOSE 8083
CMD ["node", "server.js"]
