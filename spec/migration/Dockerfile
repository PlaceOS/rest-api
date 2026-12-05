FROM placeos/crystal:latest

WORKDIR /app

COPY . /app

# Keep migrations aligned with the released runtime dependency.
ARG PLACE_MODELS_COMMIT=58b73e6dc381f86260f54d29948bb25bf7535f7f
RUN git clone --depth 1 --branch v9.126.0 https://github.com/PlaceOS/models \
    && git -C models checkout --detach "$PLACE_MODELS_COMMIT"
RUN mv ./models/migration/db ./db

ENV PATH /app/bin:$PATH

RUN shards build

ENTRYPOINT [ "/app/run.sh" ]
