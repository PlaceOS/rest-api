FROM placeos/crystal:latest

WORKDIR /app

COPY . /app

# Keep migrations aligned with the released runtime dependency.
ARG PLACE_MODELS_COMMIT=9206a690fcfb8078120a40d7552a0d9319973546
RUN git clone --depth 1 --branch v9.128.0 https://github.com/PlaceOS/models \
    && git -C models checkout --detach "$PLACE_MODELS_COMMIT"
RUN mv ./models/migration/db ./db

ENV PATH /app/bin:$PATH

RUN shards build

ENTRYPOINT [ "/app/run.sh" ]
