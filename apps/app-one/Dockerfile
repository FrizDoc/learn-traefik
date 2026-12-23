FROM node:26-alpine
WORKDIR /usr/src/app
COPY package.json server.js ./
USER node
EXPOSE 8081
CMD ["node", "server.js"]
